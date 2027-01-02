# AgentBuilder: frontend

The macOS app: Home with the brain, agents, groups with an interactive graph, templates, runs, connections, settings and the menu bar icon.

    ./run.sh            # build and launch
    ./test.sh           # tests
    CONFIG=Release ./run.sh

Needs Go (`brew install go`): the build compiles the harness from `../perturabo-backend`, puts it into `Contents/Helpers` and signs it.

Or open `AgentBuilder.xcodeproj` in Xcode. The project is generated from `project.yml`: run `xcodegen generate` after adding files.

- `AgentBuilder/Backend/AgentBackend.swift`: the protocol, the only thing screens know about. `HarnessBackend` in `Backend/Harness/` starts the harness, restarts it after a crash and talks to it. Agents are stored in `~/Library/Application Support/AgentBuilder`.
- Mock data instead of the harness (Debug): `-scenario normal`. Another data folder (Debug): `-data /path`.
- `AgentBuilder/Features/Groups/`: agent groups. The graph rules are in `Models/Group.swift`.
- The Debug menu (Debug builds only): scenarios (with mock data), brain events and a window with all components.
- `AgentBuilder/DesignSystem/`: colours, fonts, statuses, components.
- `AgentBuilder/Brain/`: brain rendering and states. Motion constants live in `BrainRenderer.Tuning`.
- `AgentBuilder/Resources/BrainShaders.msl`: shaders, compiled when the app starts.
- `Tools/generate-brain.sh`: rebuilds the shape and the traces (`brain.bin`).
- `Tools/generate-icon.sh`: redraws the app icon from `DesignSystem/LogoMark.swift`. The same mark is used in the top bar and the menu bar.
- Measuring load (Debug): `-measure YES` keeps the window on top and writes frames per second to stderr.
- Rendering a frame to PNG without a window (Debug): see the options in `BrainSnapshot.swift`.

## Languages

English and Russian, switched in Settings without a restart. Strings live in `AgentBuilder/Resources/Localizable.xcstrings`, with Russian as the source language.
Use plain `Text("…")` in screens and `L("…")` in models, menus and confirmation dialogs. Test data texts are separate, in `Backend/MockText.swift`.
After adding strings, `./run.sh build && python3 Tools/check-strings.py` shows what is missing a translation.

## Fonts

System fonts only: expanded SF Pro for titles and numbers, regular SF Pro for text, SF Mono for data. All in `DesignSystem/Theme.swift`.

## Connections

Coming later with the harness. With mock data the forms work, but tokens are not saved or sent anywhere. To see a rejected token, enter `wrong`.
