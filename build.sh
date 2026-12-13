#!/bin/zsh
# Compila Agent Bar sin Xcode (solo Command Line Tools): swiftc + bundle + icono + firma ad hoc.
# Resultado: ./Agent Bar.app  (y Agent-Bar-Mac.zip para repartir)
set -euo pipefail
project_dir="${0:A:h}"
build_dir="${AGENT_DECK_BUILD_DIR:-${TMPDIR:-/private/tmp}/agent-deck-build-$UID}"
app_dir="$build_dir/Agent Bar.app"
sdk_dir="$(xcrun --show-sdk-path)"
mkdir -p "$build_dir/modules" "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$app_dir/Contents/Helpers"
xcrun swiftc -swift-version 5 -O -target arm64-apple-macosx14.0 -sdk "$sdk_dir" \
  -module-cache-path "$build_dir/modules" -parse-as-library \
  "$project_dir"/Sources/AgentDeskApp.swift "$project_dir"/Sources/DeskModel.swift \
  "$project_dir"/Sources/DeskView.swift "$project_dir"/Sources/FloatingPanel.swift "$project_dir"/Sources/Sender.swift \
  "$project_dir"/Sources/Dictation.swift "$project_dir"/Sources/Strings.swift "$project_dir"/Sources/Chime.swift "$project_dir"/Sources/Updater.swift "$project_dir"/Sources/VoiceCommands.swift "$project_dir"/Sources/Agents.swift "$project_dir"/Sources/Keys.swift "$project_dir"/Sources/Doctor.swift "$project_dir"/Sources/DoctorLive.swift "$project_dir"/Sources/DoctorView.swift "$project_dir"/Sources/PasteTiming.swift "$project_dir"/Sources/TalkKey.swift "$project_dir"/Sources/Trading.swift "$project_dir"/Sources/TradingPane.swift "$project_dir"/Sources/TradingTicket.swift "$project_dir"/Sources/TradingAlerts.swift "$project_dir"/Sources/TraderSetupView.swift "$project_dir"/Sources/Copilot.swift "$project_dir"/Sources/CopilotLive.swift "$project_dir"/Sources/Recorder.swift "$project_dir"/Sources/RecorderCapture.swift "$project_dir"/Sources/RecorderLive.swift "$project_dir"/Sources/AgentAwake.swift "$project_dir"/Sources/AgentAwakeLive.swift "$project_dir"/Sources/DeskKey.swift "$project_dir"/Sources/Growth.swift "$project_dir"/Sources/GrowthLive.swift "$project_dir"/Sources/GrowthView.swift \
  "$project_dir"/Sources/VoiceModels.swift "${project_dir}/Sources/VoiceAudioFile.swift" "$project_dir"/Sources/OpenAIVoiceClient.swift \
  "$project_dir"/Sources/VoiceKeychain.swift "$project_dir"/Sources/VoiceRecorder.swift \
  "$project_dir"/Sources/VoiceController.swift "$project_dir"/Sources/RealtimeTranscriber.swift "$project_dir"/Sources/VoiceHotkeys.swift "$project_dir"/Sources/VoiceWorkspaceView.swift \
  "$project_dir"/Sources/FlowCore.swift "$project_dir"/Sources/FlowController.swift "$project_dir"/Sources/ClaudeHooks.swift "$project_dir"/Sources/Autopilot.swift "$project_dir"/Sources/KeyPacks.swift "$project_dir"/Sources/OnboardingView.swift "$project_dir"/Sources/FlowWorkspaceView.swift "$project_dir"/Sources/DashboardView.swift "$project_dir"/Sources/License.swift "$project_dir"/Sources/FounderLicense.swift "$project_dir"/Sources/ProView.swift "$project_dir"/Sources/ProVoice.swift \
  "$project_dir"/Sources/BoardCore.swift "$project_dir"/Sources/BoardPty.swift "$project_dir"/Sources/BoardEngine.swift "$project_dir"/Sources/BoardWindow.swift \
  -framework SwiftUI -framework AppKit -framework ServiceManagement -framework Speech -framework AVFoundation -framework Security -framework LocalAuthentication -framework IOKit -framework WebKit -framework CryptoKit -framework ScreenCaptureKit -framework CoreMedia \
  -o "$app_dir/Contents/MacOS/AgentDesk"
xcrun swiftc -swift-version 5 -O -target arm64-apple-macosx14.0 -sdk "$sdk_dir" \
  -module-cache-path "$build_dir/modules" -parse-as-library \
  "$project_dir/Sources/FlowCore.swift" "$project_dir/Helpers/FlowHookMain.swift" \
  -o "$app_dir/Contents/Helpers/AgentDeckFlowHook"
xcrun swiftc -swift-version 5 -O -target arm64-apple-macosx14.0 -sdk "$sdk_dir" \
  -module-cache-path "$build_dir/modules" -parse-as-library \
  "$project_dir/Sources/Autopilot.swift" "$project_dir/Helpers/ClaudeHookMain.swift" \
  -o "$app_dir/Contents/Helpers/AgentBarClaudeHook"
xcrun swiftc -swift-version 5 -O -sdk "$sdk_dir" -module-cache-path "$build_dir/modules" \
  "$project_dir/Sources/BuildIcon.swift" -framework AppKit -o "$build_dir/build-icon"
"$build_dir/build-icon" "$build_dir/AppIcon.iconset" "$app_dir/Contents/Resources/AppIcon.icns"
cp "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
cp "$project_dir/docs/packs/packs.json" "$app_dir/Contents/Resources/packs.json"
rm -rf "$app_dir/Contents/Resources/board"; cp -R "$project_dir/Resources/board" "$app_dir/Contents/Resources/board"
xattr -cr "$app_dir"
# Con un certificado local (el mismo que Diego OS) la identidad no cambia entre builds y macOS conserva los permisos.
identity="${AGENT_DECK_SIGN_IDENTITY:-Diego OS Local}"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$identity\""; then sign_as="$identity"; else sign_as="-"; fi
codesign --force --sign "$sign_as" "$app_dir/Contents/Helpers/AgentDeckFlowHook"
codesign --force --sign "$sign_as" "$app_dir/Contents/Helpers/AgentBarClaudeHook"
codesign --force --sign "$sign_as" "$app_dir"
codesign --verify --deep --strict "$app_dir"
plutil -lint "$app_dir/Contents/Info.plist" >/dev/null
rm -rf "$project_dir/Agent Bar.app"
ditto --norsrc --noextattr "$app_dir" "$project_dir/Agent Bar.app"
ditto --norsrc --noextattr -c -k --keepParent "$project_dir/Agent Bar.app" "$project_dir/Agent-Bar-Mac.zip"
printf 'Agent Bar compilada: %s\n' "$project_dir/Agent Bar.app"
