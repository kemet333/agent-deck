#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h}"
voice_test_dir="${AGENT_DECK_TEST_DIR:-${TMPDIR:-/private/tmp}/agent-deck-voice-tests-$UID}"
mkdir -p "$voice_test_dir/modules"
# La app entera: cada archivo debe estar en build.sh y todos juntos deben compilar (solo tipos, sin generar nada).
app_sources=("$project_dir"/Sources/*.swift)
for source_file in $app_sources; do
  if ! grep -qF -- "/Sources/${source_file:t}" "$project_dir/build.sh"; then
    printf 'FAIL: %s no está en build.sh\n' "${source_file:t}"
    exit 1
  fi
done
# BuildIcon.swift es un programa aparte.
app_sources=(${app_sources:#*/BuildIcon.swift})
sdk_dir="$(xcrun --show-sdk-path)"
xcrun swiftc -typecheck -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 -sdk "$sdk_dir" \
  -module-cache-path "$voice_test_dir/modules" $app_sources
printf 'PASS la app de Mac compila entera\n'
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/VoiceModels.swift" "${project_dir}/Sources/VoiceAudioFile.swift" "$project_dir/Sources/OpenAIVoiceClient.swift" \
 "$project_dir/Sources/VoiceKeychain.swift" "$project_dir/Sources/VoiceRecorder.swift" "$project_dir/Sources/Sender.swift" "$project_dir/Sources/PasteTiming.swift" "$project_dir/Sources/TalkKey.swift" \
 "$project_dir/Sources/Dictation.swift" "$project_dir/Sources/VoiceController.swift" "$project_dir/Sources/RealtimeTranscriber.swift" "$project_dir/Sources/Chime.swift" "$project_dir/Sources/VoiceCommands.swift" "$project_dir/Tests/VoiceChecks.swift" \
 -framework AppKit -framework Speech -framework AVFoundation -framework Security -framework LocalAuthentication -o "$voice_test_dir/voice-checks"
"$voice_test_dir/voice-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Autopilot.swift" "$project_dir/Tests/AutopilotChecks.swift" -o "$voice_test_dir/autopilot-checks"
"$voice_test_dir/autopilot-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/KeyPacks.swift" "$project_dir/Tests/PacksChecks.swift" -o "$voice_test_dir/packs-checks"
"$voice_test_dir/packs-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/Autopilot.swift" "$project_dir/Sources/VoiceCommands.swift" "$project_dir/Sources/Agents.swift" "$project_dir/Sources/Keys.swift" "$project_dir/Tests/AgentChecks.swift" \
 -framework AppKit -framework SwiftUI -o "$voice_test_dir/agent-checks"
"$voice_test_dir/agent-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/Doctor.swift" "$project_dir/Tests/DoctorChecks.swift" -o "$voice_test_dir/doctor-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/KeyPacks.swift" "$project_dir/Sources/DeskKey.swift" "$project_dir/Sources/Growth.swift" "$project_dir/Tests/GrowthChecks.swift" -o "$voice_test_dir/growth-checks"
"$voice_test_dir/growth-checks" "$project_dir/docs/packs/packs.json"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/AgentAwake.swift" "$project_dir/Tests/AwakeChecks.swift" -o "$voice_test_dir/awake-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/Keys.swift" "$project_dir/Sources/Autopilot.swift" "$project_dir/Sources/Trading.swift" "$project_dir/Sources/DeskKey.swift" "$project_dir/Tests/TradingChecks.swift" -o "$voice_test_dir/trading-checks"
"$voice_test_dir/trading-checks"
"$voice_test_dir/awake-checks"
"$voice_test_dir/doctor-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/BoardCore.swift" "$project_dir/Sources/BoardPty.swift" "$project_dir/Sources/BoardEngine.swift" "$project_dir/Tests/BoardChecks.swift" -o "$voice_test_dir/board-checks"
"$voice_test_dir/board-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/FounderLicense.swift" "$project_dir/Tests/LicenseChecks.swift" -o "$voice_test_dir/license-checks"
"$voice_test_dir/license-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/Keys.swift" "$project_dir/Sources/Autopilot.swift" "$project_dir/Sources/Trading.swift" "$project_dir/Sources/DeskKey.swift" "$project_dir/Sources/Copilot.swift" "$project_dir/Tests/CopilotChecks.swift" -o "$voice_test_dir/copilot-checks"
"$voice_test_dir/copilot-checks"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$voice_test_dir/modules" \
 "$project_dir/Sources/Strings.swift" "$project_dir/Sources/Keys.swift" "$project_dir/Sources/Autopilot.swift" "$project_dir/Sources/Trading.swift" "$project_dir/Sources/DeskKey.swift" "$project_dir/Sources/Copilot.swift" "$project_dir/Sources/Recorder.swift" "$project_dir/Tests/RecorderChecks.swift" -o "$voice_test_dir/recorder-checks"
"$voice_test_dir/recorder-checks"
# Capturas del tutorial de Mac (primera y última página, en español e inglés), con datos en una carpeta temporal vacía.
# Los PNG quedan en $voice_test_dir/tutorial. Sin sesión gráfica avisa y no falla.
xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 -sdk "$sdk_dir" -module-cache-path "$voice_test_dir/modules" \
 ${app_sources:#*/AgentDeskApp.swift} "$project_dir/Tests/OnboardingPreview.swift" \
 -framework SwiftUI -framework AppKit -framework ServiceManagement -framework Speech -framework AVFoundation -framework Security -framework LocalAuthentication -framework IOKit -framework WebKit -framework CryptoKit -framework ScreenCaptureKit -framework CoreMedia \
 -o "$voice_test_dir/onboarding-preview"
tutorial_data="$(mktemp -d "$voice_test_dir/tutorial-data.XXXXXX")"
for language in es en; do
  AGENT_DECK_FOLDER="$tutorial_data" "$voice_test_dir/onboarding-preview" "$voice_test_dir/tutorial" -appLanguage $language
done
