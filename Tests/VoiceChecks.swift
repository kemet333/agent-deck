import Foundation
import AppKit
import ApplicationServices
import Darwin

final class MockHTTP: URLProtocol, @unchecked Sendable {
    struct Reply { var status=200; var body:Data;var delay:Double=0 }
    private static let lock=NSLock()
    private static var response: ((URLRequest)->Reply)?
    private var stopped=false
    private let stateLock=NSLock()
    static func configure(_ response:@escaping(URLRequest)->Reply){lock.lock();Self.response=response;lock.unlock()}
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        Self.lock.lock();let handler=Self.response;Self.lock.unlock()
        guard let handler else{fatalError("No mock response configured; no real network allowed")}
        let reply=handler(request)
        DispatchQueue.global().asyncAfter(deadline:.now()+reply.delay){[weak self] in
            guard let self else{return};self.stateLock.lock();defer{self.stateLock.unlock()};guard !self.stopped else{return}
            self.client?.urlProtocol(self,didReceive:HTTPURLResponse(url:self.request.url!,statusCode:reply.status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
            self.client?.urlProtocol(self,didLoad:reply.body);self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading(){stateLock.lock();stopped=true;stateLock.unlock()}
}
@MainActor
final class FakeRecorder: VoiceRecording {
    var onLevel:((Float)->Void)?,onLimit:(()->Void)?,onFailure:(()->Void)?
    var starts=0,cancels=0,finishes=0
    func start()throws{starts+=1}
    func finish()throws->Data{finishes+=1;return Data("synthetic recording only".utf8)}
    func cancel(){cancels+=1}
}
/// Si algo se atasca, las pruebas fallan en vez de quedarse colgadas. Va en una cola de fondo: salta aunque el hilo principal esté bloqueado.
final class Watchdog: @unchecked Sendable {
    private let lock=NSLock()
    private var name="el arranque"
    private var time=DispatchTime.now()
    private let timer=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"voice-checks.watchdog"))
    func progress(_ name:String){lock.lock();self.name=name;time=DispatchTime.now();lock.unlock()}
    func start(limit:Double){
        progress("el arranque")
        timer.schedule(deadline:.now()+1,repeating:1)
        timer.setEventHandler{[self] in
            lock.lock();let last=name,since=time;lock.unlock()
            guard Double(DispatchTime.now().uptimeNanoseconds-since.uptimeNanoseconds)/1e9 >= limit else{return}
            print("FAIL: sin avance después de \(last)");exit(1)
        }
        timer.resume()
    }
}
@main
struct VoiceChecks {
    @MainActor static var passed=0
    static let watchdog=Watchdog()
    @MainActor static func check(_ name:String,_ value:@autoclosure()->Bool){guard value() else{fatalError("FAIL "+name)};passed+=1;print("PASS "+name);watchdog.progress(name)}
    /// Sin protección de archivo: se sospecha (sin confirmar) que con la de la app no se pueden releer con el Mac bloqueado.
    static func testStorage(_ folder:URL)->VoiceStorage{VoiceStorage(folder:folder,protection:.noFileProtection)}
    static func json(_ value:Any)->Data{try! JSONSerialization.data(withJSONObject:value)}
    static func response(_ text:String)->Data{json(["status":"completed","output":[["type":"reasoning","summary":[]],["type":"message","content":[["type":"output_text","text":text]]]]])}
    @MainActor static func wait(_ condition:()->Bool,file:StaticString=#fileID,line:UInt=#line)async{for _ in 0..<200{if condition(){return};try? await Task.sleep(nanoseconds:5_000_000)};fatalError("Timed out waiting for synthetic operation at \(file):\(line)")}
    static func body(_ r:URLRequest)->Data{if let d=r.httpBody{return d};guard let s=r.httpBodyStream else{return Data()};s.open();defer{s.close()};var d=Data(),b=[UInt8](repeating:0,count:4096);while s.hasBytesAvailable{let n=s.read(&b,maxLength:b.count);if n<=0{break};d.append(contentsOf:b.prefix(n))};return d}
    @MainActor static func main()async throws{
        setbuf(stdout,nil)
        watchdog.start(limit:120)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("agentdeck-voice-tests-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        // el portapapeles se devuelve cuando el chat ya ha leído el dictado (11/11: se pegaba lo que había copiado antes)
        let t0=Date(timeIntervalSince1970:1000)
        func at(_ d:Date,_ x:Double)->Bool{abs(d.timeIntervalSince(t0)-x)<0.001}
        check("paste restore waits for a slow chat to read",at(PasteTiming.restoreAt(tap:t0,firstRead:t0.addingTimeInterval(2.4),settle:0.6),2.7))
        check("paste restore never before Enter",at(PasteTiming.restoreAt(tap:t0,firstRead:t0.addingTimeInterval(0.05),settle:0.9),0.9))
        check("paste restore waits up to 8 s when nobody read it",at(PasteTiming.restoreAt(tap:t0,firstRead:nil,settle:0.6),8))
        check("paste restore with an early clipboard manager read keeps a wide margin",at(PasteTiming.restoreAt(tap:t0,firstRead:t0.addingTimeInterval(-0.5),settle:0.6),3))
        // una tecla que no llega al chat no se da por hecha: lo dice en una línea de la barra (solo la decisión y los textos)
        check("quick paste read by the chat is delivered",PasteTiming.outcome(pressed:true,read:true) == .delivered && PasteTiming.Outcome.delivered.notice == nil)
        let unread=PasteTiming.Outcome.unread.notice,notPressed=PasteTiming.Outcome.notPressed.notice
        check("quick paste nobody read is not delivered",PasteTiming.outcome(pressed:true,read:false) == .unread && unread?.en == "Not typed: click in the chat" && unread?.es == "No escrito: haz clic en el chat")
        check("quick paste without ⌘V is not delivered",[true,false].allSatisfy{PasteTiming.outcome(pressed:false,read:$0) == .notPressed} && notPressed != nil)
        let notices:[(en:String,es:String)?]=[unread,notPressed,PasteTiming.noPermission,PasteTiming.noClipboard]
        check("quick paste notices fit in 34 characters in both languages",notices.allSatisfy{n in n.map{[$0.en,$0.es].allSatisfy{!$0.isEmpty && $0.count<=34}} ?? false})
        // tecla para hablar (0.20): el Fn de teclados como el Aula F75 no llega al Mac; se elige otra
        let ro=TalkKey.rightOption
        check("right Option down is seen by its own side bit",ro.modifierDown(eventCode:61,flags:0x80000|0x40)==true)
        check("right Option up",ro.modifierDown(eventCode:61,flags:0)==false)
        check("left Option does not trigger right Option",ro.modifierDown(eventCode:58,flags:0x80000|0x20)==nil)
        check("right Option with left still held is released",ro.modifierDown(eventCode:61,flags:0x80000|0x20)==false)
        check("Option plus Shift is typing, not talking",ro.othersHeld(flags:0x80000|0x40|0x20000))
        check("Option alone is not other modifiers",!ro.othersHeld(flags:0x80000|0x40))
        check("letters and space cannot be the talk key",TalkKey.usable(code:0,isModifier:false)==nil && TalkKey.usable(code:49,isModifier:false)==nil)
        check("F13 can be the talk key",TalkKey.usable(code:105,isModifier:false)==TalkKey(kind:.key,code:105))
        check("Caps Lock cannot be the talk key",TalkKey.usable(code:57,isModifier:true)==nil)
        check("right Control can be the talk key",TalkKey.usable(code:62,isModifier:true) == TalkKey.rightControl)
        // atajos ⌃⌥…: se vuelven a instalar solo cuando llega el permiso de Accesibilidad
        var gate=ShortcutGate(granted:false)
        check("shortcuts stay as they are while permission is missing",!gate.update(granted:false))
        check("shortcuts are reinstalled when permission arrives",gate.update(granted:true))
        check("shortcuts are reinstalled only once",!gate.update(granted:true))
        check("losing permission reinstalls nothing",!gate.update(granted:false))
        check("shortcuts are reinstalled when permission comes back",gate.update(granted:true))
        var grantedGate=ShortcutGate(granted:true)
        check("shortcuts installed with permission are left alone",!grantedGate.update(granted:true))
        // la tecla para hablar vuelve sola si se quita y se da otra vez Accesibilidad (solo la decisión: aquí no se crea ningún tap)
        do{
            func act(_ granted:Bool,key:Bool=true,tap:Bool,active:Bool,busy:Bool=false)->TalkKeyWatch.Action{TalkKeyWatch.action(granted:granted,keyOn:key,hasTap:tap,tapActive:active,voiceBusy:busy)}
            check("talk key without permission is retired",act(false,tap:true,active:true) == .retire && act(false,tap:true,active:false) == .retire)
            check("talk key without permission is retired even while voice is in use",act(false,tap:true,active:true,busy:true) == .retire && act(false,tap:true,active:false,busy:true) == .retire)
            check("no permission and no tap does nothing",act(false,tap:false,active:false) == .nothing && act(false,tap:false,active:false,busy:true) == .nothing)
            check("missing tap is installed with permission",act(true,tap:false,active:false) == .install)
            check("inactive tap is reinstalled with permission",act(true,tap:true,active:false) == .install)
            check("nothing is installed while voice is in use",act(true,tap:false,active:false,busy:true) == .nothing && act(true,tap:true,active:false,busy:true) == .nothing)
            check("talk key turned off is never installed",[true,false].allSatisfy{granted in [true,false].allSatisfy{busy in act(granted,key:false,tap:false,active:false,busy:busy) == .nothing && act(granted,key:false,tap:true,active:false,busy:busy) != .install}})
            check("healthy talk key is left alone",act(true,tap:true,active:true) == .nothing && act(true,tap:true,active:true,busy:true) == .nothing)
            var granted=true,tap=true,active=true,busy=false,installs=0,retires=0
            func ticks(_ n:Int){
                for _ in 0..<n{
                    switch act(granted,tap:tap,active:active,busy:busy){
                    case .install:installs+=1;tap=true;active=true
                    case .retire:retires+=1;tap=false;active=false
                    case .nothing:break
                    }
                }
            }
            ticks(3);check("sequence: healthy, no actions",installs==0 && retires==0)
            granted=false;active=false;ticks(3);check("sequence: permission removed, retired only once",installs==0 && retires==1 && !tap)
            granted=true;ticks(1);check("sequence: permission back, installed",installs==1 && retires==1 && tap && active)
            ticks(3);check("sequence: healthy again, no more actions",installs==1 && retires==1)
            active=false;busy=true;ticks(3);check("sequence: inactive tap waits for voice to finish",installs==1 && retires==1)
            busy=false;ticks(3);check("sequence: inactive tap is reinstalled only once",installs==2 && retires==1 && active)
        }
        let oldPrefs=try JSONDecoder().decode(VoicePreferences.self,from:Data(#"{"fnEnabled":true}"#.utf8))
        check("old settings keep Fn",oldPrefs.talkKey == .fn)
        var withKey=VoicePreferences();withKey.talkKey = .rightControl
        let savedKey=try JSONDecoder().decode(VoicePreferences.self,from:JSONEncoder().encode(withKey)).talkKey
        check("talk key is saved",savedKey == .rightControl)
        var g=FnGesture()
        check("Fn short tap does not record",g.down(at:0).isEmpty && g.up(at:0.1).isEmpty)
        check("Fn double tap locks recording",g.down(at:0.3)==[.start] && g.state == .locked)
        check("release does not stop locked recording",g.up(at:0.35).isEmpty && g.state == .locked)
        check("next Fn press stops hands-free exactly once",g.down(at:1)==[.stop] && g.up(at:1.1).isEmpty)
        _=g.down(at:2);check("hold waits for threshold",g.held(at:2.1).isEmpty);check("hold starts once",g.held(at:2.2)==[.start] && g.held(at:2.4).isEmpty)
        check("release stops a normal hold",g.up(at:2.5)==[.stop])
        _=g.down(at:3);_=g.held(at:3.2);check("Fn+Control keeps existing recording",g.handsFree().isEmpty && g.state == .locked)
        check("Escape cancels rather than submits",g.cancel()==[.cancel] && g.up(at:3.3).isEmpty)
        _=g.down(at:4);_=g.up(at:4.1);check("expired double tap becomes a fresh hold",g.down(at:5).isEmpty && g.held(at:5.2)==[.start]);_=g.cancel()
        var prefs=VoicePreferences();prefs.expansions="mi correo => test@example.invalid\nfoo => bar\nbar => baz\nprecio => $5\\total";prefs.dictionary="Kemet\n NQ \n<invalid>\n\n"
        check("expansions have word boundaries",prefs.expand("mi correo y micorreo")=="test@example.invalid y micorreo")
        check("expansions do not cascade",prefs.expand("foo bar")=="bar baz")
        check("replacement dollar and slash are literal",prefs.expand("precio")=="$5\\total")
        check("vocabulary filters invalid hint lines",prefs.keywords==["Kemet","NQ"])
        prefs.appTones["com.synthetic.chat"] = .formal;check("tone is scoped to the captured app",prefs.tone(for:"com.synthetic.chat") == .formal && prefs.tone(for:"other") == .clean)
        check("app voice storage keeps file protection by default",VoiceStorage(folder:root).protection == .completeFileProtectionUnlessOpen)
        let storage=testStorage(root.appendingPathComponent("data"));try storage.save(prefs,name:"voice-settings.json");let settingsJSON=try String(contentsOf:storage.folder.appendingPathComponent("voice-settings.json"),encoding:.utf8);check("settings persist without credentials",storage.loadPreferences().expansions==prefs.expansions && !settingsJSON.contains("apiKey"))
        let attributes=try FileManager.default.attributesOfItem(atPath:storage.folder.appendingPathComponent("voice-settings.json").path);check("settings are user-private",(attributes[.posixPermissions] as? NSNumber)?.intValue==0o600)
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[MockHTTP.self];let session=URLSession(configuration:config),api=OpenAIVoiceClient(session:session)
        MockHTTP.configure{r in
            precondition(r.url?.absoluteString=="https://api.openai.com/v1/audio/transcriptions");precondition(r.value(forHTTPHeaderField:"Authorization")=="Bearer sk-synthetic-only")
            let b=String(decoding:body(r),as:UTF8.self);precondition(b.contains("name=\"model\"") && b.contains("gpt-transcribe") && b.contains("recording.m4a") && b.contains("synthetic"))
            return .init(body:json(["text":"  Hola Kemet.  "]))
        }
        let text=try await api.transcribe(audio:Data("synthetic".utf8),filename:"private-name.m4a",key:"sk-synthetic-only",preferences:prefs);check("multipart request and trimmed transcription",text=="Hola Kemet.")
        MockHTTP.configure{r in let b=try! JSONSerialization.jsonObject(with:body(r)) as! [String:Any];precondition(b["store"] as? Bool == false && b["input"] as? String != nil && b["tools"]==nil);return .init(body:response("Hola.\nSiguiente."))}
        let transformed=try await api.transform("hola",key:"sk-synthetic-only",preferences:prefs,tone:.clean);check("Responses aggregates message text after reasoning",transformed=="Hola.\nSiguiente.")
        MockHTTP.configure{_ in .init(status:401,body:json(["error":["message":"DO NOT SHOW private provider text sk-secret"]]))}
        do{_=try await api.transcribe(audio:Data([1]),filename:"a.wav",key:"sk-synthetic-only",preferences:prefs);fatalError("Expected auth error")}catch{check("provider error does not disclose body or key",!error.localizedDescription.contains("sk-secret") && !error.localizedDescription.contains("DO NOT SHOW"))}
        MockHTTP.configure{_ in .init(body:json(["status":"incomplete","output":[]]))};do{_=try await api.transform("original",key:"sk-synthetic-only",preferences:prefs,tone:.clean);fatalError("Expected incomplete error")}catch{check("incomplete AI output is rejected",error.localizedDescription.contains("incomplete") || error.localizedDescription.contains("terminado"))}
        var invalid=prefs;invalid.language="es\r\ninjected";do{_=try await api.transcribe(audio:Data([1]),filename:"a.wav",key:"sk-synthetic-only",preferences:invalid);fatalError("Expected validation error")}catch{check("invalid language rejected before request",true)}
        do{_=try await api.transcribe(audio:Data([1]),filename:"a.exe",key:"sk-synthetic-only",preferences:prefs);fatalError("Expected format error")}catch{check("unsupported file rejected",true)}
        let recorder=FakeRecorder();var permit:CheckedContinuation<Bool,Never>?
        let voice=VoiceController(storage:testStorage(root.appendingPathComponent("controller")),client:api,recorder:recorder,keyProvider:{"sk-synthetic-only"},microphonePermission:{await withCheckedContinuation{permit=$0}},frontApp:{("Synthetic app","test.synthetic")})
        voice.preferences.autoPaste=false;voice.preferences.tone = .verbatim
        voice.start();await wait{permit != nil};voice.stop();permit?.resume(returning:true);try? await Task.sleep(nanoseconds:20_000_000)
        check("release during permission cannot start microphone later",recorder.starts==0 && voice.phase == .idle)
        let ready=VoiceController(storage:testStorage(root.appendingPathComponent("ready")),client:api,recorder:recorder,keyProvider:{"sk-synthetic-only"},microphonePermission:{true},frontApp:{("Synthetic app","test.synthetic")})
        ready.preferences.autoPaste=false;ready.preferences.tone = .verbatim
        check("fake recorder never opens the live transcriber",ready.preferences.streaming && !ready.usesLiveTranscriber)
        // sin `recorder` es la grabadora real, como en la app; no se llama a start, así que no se abre el micro
        let realRecorder=VoiceController(storage:testStorage(root.appendingPathComponent("real-recorder")),client:api,keyProvider:{"sk-synthetic-only"},microphonePermission:{false},frontApp:{("Synthetic app","test.synthetic")})
        check("real recorder keeps the live transcriber",realRecorder.usesLiveTranscriber)
        MockHTTP.configure{_ in .init(body:json(["text":"Synthetic microphone transcript."]))}
        ready.start();await wait{ready.phase == .listening};ready.stop();await wait{ready.phase == .draft};check("Fn pipeline recording→API→draft→history",ready.draft=="Synthetic microphone transcript." && ready.history.count==1 && recorder.finishes==1)
        check("text history persists",testStorage(root.appendingPathComponent("ready")).loadHistory().first?.text==ready.draft)
        ready.discardDraft();MockHTTP.configure{_ in .init(body:json(["text":"MUST NEVER REAPPEAR"]),delay:0.08)}
        ready.start();await wait{ready.phase == .listening};ready.stop();ready.cancel();try? await Task.sleep(nanoseconds:120_000_000)
        check("Escape discards in-flight response",ready.phase == .idle && ready.draft.isEmpty && ready.history.count==1)
        let audioFile=root.appendingPathComponent("fixture.wav");try Data("synthetic file".utf8).write(to:audioFile)
        ready.preferences.tone = .clean
        MockHTTP.configure{r in r.url!.path.contains("transcriptions") ? .init(body:json(["text":"Original transcript"] )):.init(status:429,body:json(["error":"quota"]))}
        ready.importFile(audioFile);await wait{ready.phase == .failed};check("cleanup failure keeps original draft",ready.draft=="Original transcript" && ready.raw=="Original transcript" && ready.canRetry)
        MockHTTP.configure{r in precondition(r.url!.path=="/v1/responses");return .init(body:response("Clean transcript"))}
        ready.retry();await wait{ready.phase == .draft};check("retry cleanup does not retranscribe audio",ready.draft=="Clean transcript")
        ready.discardDraft();let entry=VoiceRecord(text:"Synthetic meeting text",source:"Fixture",kind:"file")
        MockHTTP.configure{r in let b=String(decoding:body(r),as:UTF8.self);precondition(b.contains("Summarize only"));return .init(status:429,body:json(["error":"quota"]))}
        ready.summarize(entry);await wait{ready.phase == .failed}
        MockHTTP.configure{r in let b=String(decoding:body(r),as:UTF8.self);precondition(b.contains("Summarize only"));return .init(body:response("Summary, synthetic only."))}
        ready.retry();await wait{ready.phase == .draft};check("summary retry preserves its operation",ready.draft=="Summary, synthetic only." && ready.history.first?.kind=="summary")
        let capturedTarget=TextTarget(pid:424242,app:"Synthetic target",bundle:"test.synthetic.chat",field:AXUIElementCreateApplication(424242),window:nil,selection:CFRange(location:0,length:0),selectedText:nil)
        var finishDelivery:((Result<Void,Error>)->Void)?,mayDeliver:(()->Bool)?
        let deliveryVoice=VoiceController(storage:testStorage(root.appendingPathComponent("delivery")),client:api,recorder:FakeRecorder(),keyProvider:{"sk-synthetic-only"},microphonePermission:{true},captureTarget:{_ in capturedTarget},deliverText:{_,_,_,_,_,allow,done in mayDeliver=allow;finishDelivery=done},frontApp:{("Synthetic app","test.synthetic")})
        deliveryVoice.preferences.tone = .verbatim;deliveryVoice.preferences.autoPaste=true
        MockHTTP.configure{_ in .init(body:json(["text":"Original draft"]))}
        deliveryVoice.start();await wait{deliveryVoice.phase == .listening};deliveryVoice.stop();await wait{deliveryVoice.phase == .inserting}
        check("insertion is an active phase",deliveryVoice.active && finishDelivery != nil)
        deliveryVoice.draft="Edited while finishing";finishDelivery?(.success(()))
        check("delivery completion preserves a newer edited draft",deliveryVoice.phase == .draft && deliveryVoice.draft=="Edited while finishing")
        deliveryVoice.insertDraft();await wait{deliveryVoice.phase == .inserting};deliveryVoice.cancel()
        check("cancel invalidates pending insertion",mayDeliver?()==false)
        finishDelivery?(.success(()));check("old insertion callback cannot revive cancelled draft",deliveryVoice.phase == .idle && deliveryVoice.draft.isEmpty)
        deliveryVoice.draft="Edited while finishing"
        deliveryVoice.shutdown()
        let recovered=VoiceController(storage:testStorage(root.appendingPathComponent("delivery")),client:api,recorder:FakeRecorder(),keyProvider:{""},microphonePermission:{false},frontApp:{("Synthetic app","test.synthetic")})
        check("draft survives shutdown and reopening without auto-insertion",recovered.phase == .draft && recovered.draft=="Edited while finishing" && !recovered.active)
        var keyWrites=0
        let credentialVoice=VoiceController(storage:testStorage(root.appendingPathComponent("credentials")),client:api,recorder:FakeRecorder(),keyProvider:{"sk-synthetic-only"},microphonePermission:{true},saveCredential:{_ in keyWrites+=1;throw VoiceServiceError(message:"Synthetic Keychain failure")},removeCredential:{keyWrites+=1;throw VoiceServiceError(message:"Synthetic Keychain failure")},frontApp:{("Synthetic app","test.synthetic")})
        credentialVoice.saveKey("synthetic");check("idle credential failure does not change operation phase",credentialVoice.phase == .idle)
        credentialVoice.preferences.autoPaste=false;credentialVoice.preferences.tone = .verbatim;credentialVoice.start();await wait{credentialVoice.phase == .listening};let priorWrites=keyWrites
        credentialVoice.saveKey("other");credentialVoice.removeKey();check("key mutations are rejected during recording without losing active state",credentialVoice.phase == .listening && keyWrites==priorWrites)
        credentialVoice.cancel()
        ready.discardDraft();MockHTTP.configure{r in r.url!.path.contains("transcriptions") ? .init(body:json(["text":"Recover this transcript"])):.init(body:response("Too late"),delay:0.1)}
        ready.importFile(audioFile);await wait{ready.phase == .cleaning};ready.shutdown()
        let recoveredProcessing=VoiceController(storage:testStorage(root.appendingPathComponent("ready")),client:api,recorder:FakeRecorder(),keyProvider:{""},microphonePermission:{false},frontApp:{("Synthetic app","test.synthetic")})
        check("shutdown during cleanup preserves the original transcript",recoveredProcessing.draft=="Recover this transcript" && recoveredProcessing.phase == .draft)
        try? await Task.sleep(nanoseconds:150_000_000);check("cancelled cleanup cannot overwrite recovered transcript",recoveredProcessing.draft=="Recover this transcript")
        let oldSettings=try? JSONDecoder().decode(VoicePreferences.self,from:Data(#"{"engine":"apple","autoEnter":false,"tone":"formal"}"#.utf8))
        check("older settings files keep their values and get new defaults",oldSettings?.engine == .apple && oldSettings?.autoEnter == false && oldSettings?.tone == .formal && oldSettings?.promptInAIApps == true)
        check("voice sends with Enter by default (Diego, 06/11), terminals stay guarded",VoicePreferences().autoEnter && VoicePreferences().guardTerminal)
        var localPermissionRequests=0
        let localOverride=VoiceController(storage:testStorage(root.appendingPathComponent("tone-local")),client:api,recorder:FakeRecorder(),keyProvider:{""},microphonePermission:{localPermissionRequests+=1;return false},frontApp:{("Synthetic", "test.synthetic")})
        localOverride.preferences.engine = .apple;localOverride.preferences.autoPaste=false;localOverride.preferences.tone = .clean;localOverride.preferences.appTones["test.synthetic"] = .verbatim
        localOverride.start();await wait{localOverride.phase == .failed};check("per-app verbatim override does not require OpenAI key",localPermissionRequests==1)
        var appleAsks=0
        let appleDefault=VoiceController(storage:testStorage(root.appendingPathComponent("apple-default")),client:api,recorder:FakeRecorder(),keyProvider:{""},microphonePermission:{appleAsks+=1;return false},frontApp:{("Synthetic", "test.synthetic")})
        appleDefault.preferences.engine = .apple;appleDefault.preferences.autoPaste=false;appleDefault.preferences.tone = .clean
        appleDefault.start();await wait{appleDefault.phase == .failed};check("Apple works without an OpenAI key on default settings",appleAsks==1)
        let cloudOverride=VoiceController(storage:testStorage(root.appendingPathComponent("tone-cloud")),client:api,recorder:FakeRecorder(),keyProvider:{""},microphonePermission:{localPermissionRequests+=1;return false},frontApp:{("Synthetic", "test.synthetic")})
        cloudOverride.preferences.engine = .apple;cloudOverride.preferences.autoPaste=false;cloudOverride.preferences.tone = .verbatim;cloudOverride.preferences.appTones["test.synthetic"] = .clean
        cloudOverride.start();check("per-app cleanup requires key before recording",cloudOverride.phase == .failed && localPermissionRequests==1)
        check("restored draft offers copy, not insertion into stale target",!recovered.canInsertOriginal)
        let regularAudio=try VoiceAudioFile.read(audioFile);check("regular local audio file is read within cap",regularAudio==Data("synthetic file".utf8))
        let huge=root.appendingPathComponent("huge.wav");FileManager.default.createFile(atPath:huge.path,contents:nil);let writer=try FileHandle(forWritingTo:huge);try writer.truncate(atOffset:26_000_000);try writer.close()
        do{_=try VoiceAudioFile.read(huge);fatalError("Expected size rejection")}catch{check("oversized regular file rejected before allocation/upload",true)}
        let link=root.appendingPathComponent("linked.wav");try FileManager.default.createSymbolicLink(at:link,withDestinationURL:huge)
        ready.discardDraft();ready.importFile(link);check("symlink cannot bypass limit or retain oversized audio",ready.phase == .failed && !ready.canRetry)
        let pipe=root.appendingPathComponent("pipe.wav");guard mkfifo(pipe.path,0o600)==0 else{fatalError("fixture fifo")}
        do{_=try VoiceAudioFile.read(pipe);fatalError("Expected pipe rejection")}catch{check("pipe is rejected without waiting for a writer",true)}
        // si falla la transcripción, la grabación se guarda en memoria hasta reintentarla o descartarla (antes se borraba a los 6 s)
        do{
            var currentKey="sk-synthetic-old",deliveries=0
            let briefFolder=root.appendingPathComponent("saved-brief")
            // el aviso del fallo dura 20 ms: así se ve la vuelta a reposo sin esperar 6 s
            let brief=VoiceController(storage:testStorage(briefFolder),client:api,recorder:FakeRecorder(),keyProvider:{currentKey},microphonePermission:{true},captureTarget:{_ in capturedTarget},deliverText:{_,_,_,_,_,_,done in deliveries+=1;done(.success(()))},frontApp:{("Synthetic app","test.synthetic")},failureReset:0.02)
            brief.preferences.autoPaste=true;brief.preferences.tone = .verbatim
            MockHTTP.configure{_ in .init(status:500,body:json(["error":"down"]))}
            brief.start();await wait{brief.phase == .listening};brief.stop();await wait{brief.phase == .idle}
            check("failed transcription keeps the recording after going back to idle",brief.canRetry && brief.hasSavedRecording && brief.message.isEmpty && brief.draft.isEmpty && brief.history.isEmpty)
            let files=try FileManager.default.contentsOfDirectory(at:briefFolder,includingPropertiesForKeys:nil)
            check("saved recording is never written to disk or voice.log",!files.isEmpty && files.allSatisfy{((try? Data(contentsOf:$0)) ?? Data()).range(of:Data("synthetic recording only".utf8)) == nil})
            brief.retry();check("retrying a saved recording is an active operation",brief.phase == .transcribing && !brief.canRetry)
            await wait{brief.phase == .idle};check("a retry that fails again keeps the recording",brief.canRetry && brief.hasSavedRecording)
            currentKey="sk-synthetic-new";brief.preferences.transcriptionModel="gpt-synthetic-2"
            MockHTTP.configure{r in
                precondition(r.url!.path.contains("transcriptions") && r.value(forHTTPHeaderField:"Authorization")=="Bearer sk-synthetic-new")
                let b=String(decoding:body(r),as:UTF8.self);precondition(b.contains("gpt-synthetic-2") && b.contains("recording.m4a") && b.contains("synthetic recording only"))
                return .init(body:json(["text":"Recovered dictation."]))
            }
            brief.retry();await wait{brief.phase == .draft}
            check("retry uses the current key and settings and leaves a draft",brief.draft=="Recovered dictation." && brief.history.first?.text=="Recovered dictation." && brief.history.first?.source=="Synthetic target")
            check("retry never delivers to the old chat",deliveries==0 && !brief.canInsertOriginal)
            check("a successful retry deletes the recording",!brief.hasSavedRecording)
            brief.discardDraft();MockHTTP.configure{_ in .init(status:500,body:json(["error":"down"]))}
            brief.start();await wait{brief.phase == .listening};brief.stop();await wait{brief.phase == .idle}
            brief.draft="Unsaved note";MockHTTP.configure{_ in .init(body:json(["text":"Second recovery."]))}
            brief.retry();await wait{brief.phase == .draft}
            check("retry saves a pending draft to history first",brief.draft=="Second recovery." && brief.history.contains{$0.text=="Unsaved note" && $0.kind=="draft"})
            brief.discardDraft();MockHTTP.configure{_ in .init(body:json(["text":"   "]))}
            brief.start();await wait{brief.phase == .listening};brief.stop();await wait{brief.phase == .idle}
            check("a reply without speech does not keep the recording",!brief.canRetry && !brief.hasSavedRecording && deliveries==0)

            // con el plazo de siempre (6 s): todo esto pasa mientras el aviso del fallo sigue a la vista
            var steadyDeliveries=0,workspaceOpens=0
            let steady=VoiceController(storage:testStorage(root.appendingPathComponent("saved-steady")),client:api,recorder:FakeRecorder(),keyProvider:{"sk-synthetic-only"},microphonePermission:{true},captureTarget:{_ in capturedTarget},deliverText:{_,_,_,_,_,_,done in steadyDeliveries+=1;done(.success(()))},frontApp:{("Synthetic app","test.synthetic")})
            steady.showWorkspace={workspaceOpens+=1}
            steady.preferences.autoPaste=true;steady.preferences.tone = .verbatim
            MockHTTP.configure{_ in .init(status:500,body:json(["error":"down"]))}
            steady.start();await wait{steady.phase == .listening};steady.stop();await wait{steady.phase == .failed}
            check("failure message keeps the reason and says the recording is saved",steady.message.contains("HTTP 500") && steady.message.contains(T.s("The recording is saved","La grabación está guardada")) && steady.canRetry)
            MockHTTP.configure{_ in .init(body:json(["text":"New dictation."]))}
            steady.start();await wait{steady.phase == .listening}
            check("a new dictation starts right after the failure without opening the window",workspaceOpens==0 && steady.message.isEmpty)
            steady.stop();await wait{steady.phase == .idle}
            check("a successful new dictation keeps the saved recording",steadyDeliveries==1 && steady.hasSavedRecording && steady.canRetry)
            steady.start();await wait{steady.phase == .listening};steady.deleteSavedRecording()
            check("the recording cannot be deleted during an operation",steady.phase == .listening && steady.hasSavedRecording)
            steady.cancel()
            check("cancelling another dictation keeps the saved recording",steady.phase == .idle && steady.hasSavedRecording && steady.canRetry)
            steady.draft="Pending note";steady.discardDraft()
            check("discard keeps the saved recording",steady.phase == .idle && steady.draft.isEmpty && steady.hasSavedRecording && steady.canRetry)
            steady.draft="Keep this note";steady.deleteSavedRecording()
            check("deleting the saved recording keeps the pending draft",steady.draft=="Keep this note" && !steady.hasSavedRecording && !steady.canRetry)
            steady.discardDraft()

            MockHTTP.configure{_ in .init(status:500,body:json(["error":"down"]))}
            steady.importFile(audioFile);await wait{steady.phase == .failed};check("failed file transcription keeps the file audio",steady.hasSavedRecording && steady.canRetry)
            MockHTTP.configure{_ in .init(body:json(["text":"   "]))}
            steady.retry();await wait{steady.phase == .failed}
            check("a retry without speech keeps the recording and says so",steady.hasSavedRecording && steady.message==T.s("No speech was recognised in the saved recording. If you don't need it, delete it in the Voice window.","No se ha reconocido voz en la grabación guardada. Si no la necesitas, bórrala en la ventana de Voz."))
            // otro archivo se transcribe, pero falla su limpieza: Reintentar sigue siendo el del texto y la grabación no se toca
            steady.preferences.tone = .clean
            MockHTTP.configure{r in r.url!.path.contains("transcriptions") ? .init(body:json(["text":"Second file transcript"])):.init(status:429,body:json(["error":"quota"]))}
            steady.importFile(audioFile);await wait{steady.phase == .failed && !steady.raw.isEmpty}
            MockHTTP.configure{r in precondition(r.url!.path=="/v1/responses");return .init(body:response("Second file, clean."))}
            steady.retry();await wait{steady.phase == .draft};check("cleanup retry goes first and keeps the saved recording",steady.draft=="Second file, clean." && steady.hasSavedRecording)
            steady.preferences.tone = .verbatim
            MockHTTP.configure{_ in .init(body:json(["text":"MUST NEVER APPEAR"]),delay:0.08)}
            steady.retry();steady.cancel();try? await Task.sleep(nanoseconds:120_000_000)
            check("cancelling a retry keeps the saved recording",steady.phase == .idle && steady.draft.isEmpty && steady.hasSavedRecording)
            MockHTTP.configure{r in let b=String(decoding:body(r),as:UTF8.self);precondition(b.contains("recording.wav") && b.contains("synthetic file"));return .init(body:json(["text":"Recovered file."]))}
            steady.retry();await wait{steady.phase == .draft}
            check("retrying a file keeps its name and origin",steady.draft=="Recovered file." && steady.history.first?.source=="fixture.wav" && !steady.hasSavedRecording && steadyDeliveries==1)
            // falla la limpieza de un archivo y se usa el literal: la tecla de hablar tiene que seguir grabando
            let literal=VoiceController(storage:testStorage(root.appendingPathComponent("literal")),client:api,recorder:FakeRecorder(),keyProvider:{"sk-synthetic-only"},microphonePermission:{true},frontApp:{("Synthetic app","test.synthetic")})
            literal.preferences.autoPaste=false;literal.preferences.tone = .clean
            MockHTTP.configure{r in r.url!.path.contains("transcriptions") ? .init(body:json(["text":"Literal file transcript"])):.init(status:429,body:json(["error":"quota"]))}
            literal.importFile(audioFile);await wait{literal.phase == .failed}
            literal.useOriginal();literal.start();await wait{literal.phase == .listening}
            check("the talk key records after using the original of a failed cleanup",literal.draft.isEmpty && literal.history.contains{$0.text=="Literal file transcript"})
            literal.cancel()
            brief.shutdown();steady.shutdown();literal.shutdown()
        }
        // un dictado que no llega al chat: se copia, se avisa y no cuenta como enviado (entrega y portapapeles falsos)
        do{
            var result:Result<Void,Error> = .failure(VoiceServiceError(message:"Synthetic delivery failure"))
            var copies:[String]=[],delivered:[String]=[],undelivered:[String]=[]
            var hold=false,finish:((Result<Void,Error>)->Void)?
            let folder=root.appendingPathComponent("undelivered")
            let lost=VoiceController(storage:testStorage(folder),client:api,recorder:FakeRecorder(),keyProvider:{"sk-synthetic-only"},microphonePermission:{true},captureTarget:{_ in capturedTarget},deliverText:{_,_,_,_,_,_,done in if hold{finish=done}else{done(result)}},frontApp:{("Synthetic app","test.synthetic")},copyText:{copies.append($0)})
            lost.onDelivered={delivered.append($0)};lost.onUndelivered={undelivered.append($0)}
            lost.preferences.autoPaste=true;lost.preferences.tone = .verbatim
            let said="Synthetic undelivered dictation."
            MockHTTP.configure{_ in .init(body:json(["text":said]))}
            lost.start();await wait{lost.phase == .listening};lost.stop();await wait{lost.phase == .idle}
            check("a failed delivery copies the text once and warns once",copies==[said] && undelivered==[said])
            check("a failed delivery never counts as sent",delivered.isEmpty)
            check("a failed delivery leaves voice idle and keeps the text in history",!lost.active && lost.draft.isEmpty && lost.message.isEmpty && lost.history.first?.text==said)
            let voiceLog=(try? String(contentsOf:folder.appendingPathComponent("voice.log"),encoding:.utf8)) ?? ""
            check("a failed delivery logs the reason, never the dictation",voiceLog.contains("envío: Synthetic delivery failure") && !voiceLog.contains(said))
            result = .success(());copies=[];undelivered=[]
            lost.start()
            check("dictating again works right after a failed delivery",lost.active)
            await wait{lost.phase == .listening};lost.stop();await wait{lost.phase == .idle}
            check("a successful delivery counts as sent once, without warning or copy",delivered==[said] && undelivered.isEmpty && copies.isEmpty)
            result = .failure(CancellationError());delivered=[]
            lost.start();await wait{lost.phase == .listening};lost.stop();await wait{lost.phase == .idle}
            check("a cancelled delivery neither warns, counts nor copies",delivered.isEmpty && undelivered.isEmpty && copies.isEmpty && lost.draft.isEmpty)
            hold=true
            lost.start();await wait{lost.phase == .listening};lost.stop();await wait{finish != nil}
            lost.draft="Edited while failing";finish?(.failure(VoiceServiceError(message:"Synthetic delivery failure")))
            check("a failed delivery keeps a draft edited meanwhile",lost.phase == .idle && lost.draft=="Edited while failing" && copies==[said] && undelivered==[said] && delivered.isEmpty)
            let notice=PasteTiming.undelivered
            check("undelivered notice fits in 34 characters in both languages",[notice.en,notice.es].allSatisfy{!$0.isEmpty && $0.count<=34})
            lost.shutdown()
        }
        // órdenes dichas al final
        let c1=SpokenCommands.parse("Revisa el login, y envíalo.");check("spoken «y envíalo» sends and is removed",c1.text=="Revisa el login" && c1.send==true)
        let c2=SpokenCommands.parse("Arregla el test, no lo envíes");check("spoken «no lo envíes» holds Enter",c2.text=="Arregla el test" && c2.send==false)
        check("spoken «cancela» cancels",SpokenCommands.parse("Esto es una prueba, cancela.").cancel)
        check("spoken «nueva línea» becomes a line break",SpokenCommands.parse("uno nueva línea dos").text=="uno\ndos")
        let c3=SpokenCommands.parse("Revisa la PR en inglés y envía");check("spoken rewrite + send combine",c3.text=="Revisa la PR" && c3.send==true && c3.rewrite?.contains("English")==true)
        check("normal sentences with «envío» are untouched",SpokenCommands.parse("La hora de envío es mañana").send==nil && SpokenCommands.parse("No quiero que se envíe nada raro").text=="No quiero que se envíe nada raro")
        session.invalidateAndCancel();print("VOICE_CHECKS_OK \(passed) — synthetic only; no microphone, AX target, Keychain write, real API or external message")
    }
}
