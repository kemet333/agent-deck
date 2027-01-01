import AppKit

/// The event tap lives on the main run loop. It consumes only our Fn gesture and Escape during voice,
/// leaving normal typing and the existing deck shortcuts untouched.
@MainActor
final class VoiceHotkeys {
    private var tap: CFMachPort?
    private var runSource: CFRunLoopSource?
    private var local: Any?
    private var delayed: DispatchWorkItem?
    private var gesture=FnGesture()
    private var command=false,ownsFn=false,suppressEscapeUp=false
    private var revision=0
    private let voice: VoiceController
    /// Hay tap, aunque el sistema lo haya desactivado (por ejemplo, al quitar Accesibilidad).
    var tapExists: Bool { tap != nil }
    /// La tecla escucha de verdad: hay tap y sigue activo.
    var hasTap: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    private static var missingPermission: String { T.s("Accessibility permission is missing. Once you allow it, the talk key turns on by itself a few seconds later. The Dictate button works without this shortcut.","Falta el permiso de Accesibilidad. Cuando lo des, la tecla para hablar se activa sola unos segundos después. El botón Dictar funciona sin este atajo.") }
    init(voice:VoiceController){self.voice=voice}
    func install(){
        voice.stillWanted={[weak self] in guard let self else{return false};return self.gesture.state == .holding || self.gesture.state == .locked}
        uninstall()
        local=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] event in
            let consumed=MainActor.assumeIsolated{if event.keyCode==53,self?.voice.active==true{self?.cancel();return true};return false}
            return consumed ? nil:event
        }
        let key=voice.preferences.talkKey
        guard voice.preferences.fnEnabled else{voice.shortcutStatus=T.s("The talk key is off. The Dictate button remains available.","La tecla para hablar está apagada. El botón Dictar sigue disponible.");return}
        // clics y rueda: con una modificadora como tecla para hablar, ⌃+clic o ⌃+rueda no son para hablar (12/11)
        let mask=(1<<CGEventType.flagsChanged.rawValue)|(1<<CGEventType.keyDown.rawValue)|(1<<CGEventType.keyUp.rawValue)|(1<<CGEventType.leftMouseDown.rawValue)|(1<<CGEventType.rightMouseDown.rawValue)|(1<<CGEventType.otherMouseDown.rawValue)|(1<<CGEventType.scrollWheel.rawValue)
        let callback: CGEventTapCallBack = {_,type,event,ref in
            guard let ref else{return Unmanaged.passUnretained(event)}
            let handler=Unmanaged<VoiceHotkeys>.fromOpaque(ref).takeUnretainedValue()
            let consumed=MainActor.assumeIsolated{handler.handle(type,event)}
            return consumed ? nil:Unmanaged.passUnretained(event)
        }
        guard let port=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:CGEventMask(mask),callback:callback,userInfo:Unmanaged.passUnretained(self).toOpaque()) else{
            voice.shortcutStatus=Self.missingPermission;return
        }
        tap=port;runSource=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,port,0)
        if let runSource{CFRunLoopAddSource(CFRunLoopGetMain(),runSource,.commonModes)}
        CGEvent.tapEnable(tap:port,enable:true)
        voice.shortcutStatus = key.kind == .fn
            ? T.s("Fn ready · hold, double-tap or Fn+Control · Fn+Option edits selection","Fn listo · mantener, doble toque o Fn+Control · Fn+Opción edita la selección")
            : T.s("\(key.name) ready · hold to talk, double-tap for hands-free","\(key.name) lista · mantener para hablar, doble toque para manos libres")
    }
    func uninstall(){
        dropTap()
        if let local{NSEvent.removeMonitor(local)};local=nil
    }
    /// Se ha quitado Accesibilidad: fuera el tap, y se dice por qué. Escape sigue valiendo en las ventanas de Agent Bar.
    func retire(){
        let held=gesture.state == .holding || gesture.state == .locked
        dropTap()
        // sin tap ya no llegará el «soltar» de la tecla: se termina lo que ella empezó, para no dejar el micro abierto
        if held{voice.stop()}
        voice.shortcutStatus=Self.missingPermission
    }
    private func dropTap(){
        revision+=1;delayed?.cancel();delayed=nil;_ = gesture.cancel();ownsFn=false
        if let runSource{CFRunLoopRemoveSource(CFRunLoopGetMain(),runSource,.commonModes)}
        if let tap{CGEvent.tapEnable(tap:tap,enable:false);CFMachPortInvalidate(tap)}
        runSource=nil;tap=nil
        voice.dropPrewarm() // lo grabado por adelantado, si la tecla estaba bajando justo ahora
    }
    private func cancel(){revision+=1;delayed?.cancel();_ = gesture.cancel();if voice.active{voice.cancel()};voice.dropPrewarm()}
    private func apply(_ actions:[FnGesture.Action]){
        let edit=command,epoch=revision
        for a in actions{
            if a == .cancel{cancel();continue}
            DispatchQueue.main.async{[weak self] in guard let self,self.revision==epoch else{return};switch a{case .start:DoctorLive.lastFn=Date();self.voice.log("Fn: empieza ("+(self.gesture.state == .locked ? "manos libres" : "mantener")+")");self.voice.start(command:edit);case .stop:self.voice.log("Fn: para");self.voice.stop();case .cancel:break}}
        }
    }
    private func canUseFn()->Bool{
        if voice.preferences.avoidVowenConflict && NSWorkspace.shared.runningApplications.contains(where:{($0.bundleIdentifier ?? "").lowercased().contains("vowen")}){
            voice.note(T.s("Quit Vowen or disable its Fn shortcut and then the conflict guard in Voice settings. Agent Bar does not change Vowen.","Cierra Vowen o desactiva su Fn y después la protección de conflictos en Voz. Agent Bar no modifica Vowen."));return false
        }
        return true
    }
    private func handle(_ type:CGEventType,_ event:CGEvent)->Bool{
        if type == .tapDisabledByTimeout{if let tap,Sender.accessibilityGranted(prompt:false){CGEvent.tapEnable(tap:tap,enable:true)};return false}
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown || type == .scrollWheel {
            // un clic o la rueda con la tecla para hablar pulsada (⌃+clic, ⌃+rueda): no era para hablar
            if ownsFn,voice.preferences.talkKey.kind == .modifier {ownsFn=false;delayed?.cancel();apply(gesture.cancel())}
            return false
        }
        if type == .tapDisabledByUserInput{cancel();voice.shortcutStatus=T.s("The system turned off the talk key. With Accessibility allowed, it turns back on by itself a few seconds later.","El sistema ha desactivado la tecla para hablar. Con el permiso de Accesibilidad dado, se activa sola unos segundos después.");return false}
        let code=event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp,code==53,suppressEscapeUp{suppressEscapeUp=false;return true}
        if type == .keyDown,code==53,(voice.active || gesture.state == .holding || gesture.state == .locked){cancel();suppressEscapeUp=true;return true}
        guard voice.preferences.fnEnabled else{return false}
        let key=voice.preferences.talkKey
        if key.kind != .fn { return handleOther(key,type,event,Int(code)) }
        let flags=NSEvent.ModifierFlags(rawValue:UInt(event.flags.rawValue)),fn=flags.contains(.function),mods=flags.intersection([.command,.control,.option,.shift])
        let now=ProcessInfo.processInfo.systemUptime
        // Release order does not matter for Fn+Control: releasing Fn first must not cancel hands-free.
        if type == .flagsChanged,code==63,!fn{
            delayed?.cancel();let owned=ownsFn;ownsFn=false;apply(gesture.up(at:now))
            // si no llegó a dictar (un toque suelto), lo grabado por adelantado se tira cuando ya no hace falta
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6){[weak self] in self?.voice.dropPrewarm()}
            return owned
        }
        if type == .keyDown{if fn && code != 63{delayed?.cancel();apply(gesture.cancel())};return false}
        guard type == .flagsChanged else{return false}
        if fn && mods == [.control],(ownsFn || code==63){
            guard canUseFn() else{return false};ownsFn=true;command=false;delayed?.cancel();apply(gesture.handsFree());return true
        }
        guard mods.isEmpty || mods == [.option] else{delayed?.cancel();apply(gesture.cancel());return false}
        guard fn,(code==63 || (ownsFn && mods == [.option])) else{return false}
        guard canUseFn() else{return false}
        ownsFn=true;command=mods == [.option];if !command && !voice.active{voice.prewarm()};apply(gesture.down(at:now));delayed?.cancel()
        let work=DispatchWorkItem{[weak self] in guard let self else{return};self.apply(self.gesture.held(at:ProcessInfo.processInfo.systemUptime))}
        delayed=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.185,execute:work)
        return true
    }

    /// Otra tecla para hablar (0.20): una modificadora de un lado o una tecla que no escribe (F13, Inicio…).
    /// Una modificadora nunca se traga (las demás apps la siguen viendo); si se usa para escribir (⌥2 = @, ⌥ + ⇧…),
    /// la grabación se cancela. Una tecla normal sí se traga: no debe hacer nada más.
    private func handleOther(_ key:TalkKey,_ type:CGEventType,_ event:CGEvent,_ code:Int)->Bool{
        let now=ProcessInfo.processInfo.systemUptime,raw=event.flags.rawValue
        func press(){
            guard canUseFn() else{return}
            ownsFn=true;command=false;if !voice.active{voice.prewarm()};apply(gesture.down(at:now));delayed?.cancel()
            let work=DispatchWorkItem{[weak self] in guard let self else{return};self.apply(self.gesture.held(at:ProcessInfo.processInfo.systemUptime))}
            delayed=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.185,execute:work)
        }
        func release(){
            delayed?.cancel();ownsFn=false;apply(gesture.up(at:now))
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6){[weak self] in self?.voice.dropPrewarm()}
        }
        switch key.kind {
        case .modifier:
            if type == .flagsChanged,let down=key.modifierDown(eventCode:code,flags:raw){
                if down {
                    if key.othersHeld(flags:raw) || raw & 0x800000 != 0 {delayed?.cancel();apply(gesture.cancel());return false}
                    press()
                } else if ownsFn { release() }
                return false
            }
            if ownsFn,(type == .keyDown || (type == .flagsChanged && key.othersHeld(flags:raw))) {
                ownsFn=false;delayed?.cancel();apply(gesture.cancel())
            }
            return false
        case .key:
            guard code==key.code,type == .keyDown || type == .keyUp else{return false}
            if type == .keyDown { if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { press() } }
            else { release() }
            return true
        case .fn:
            return false
        }
    }
}
