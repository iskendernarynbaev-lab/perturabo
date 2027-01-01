# AgentBuilder: фронтенд

Готовы шаги 1 (мозг), 2 (каркас), 3 (Главная), 4 (создание агента), 5 (шаблон Jira и подключения), 6 (агенты и запуски), 7 (настройки и строка меню) и 8 (полировка). Ещё есть группы агентов с интерактивным графом (`Features/Groups`, правила графа в `Models/Group.swift`).

    ./run.sh            # собрать и запустить
    ./test.sh           # тесты
    CONFIG=Release ./run.sh

Или открыть `AgentBuilder.xcodeproj` в Xcode. Проект создан из `project.yml`: после добавления файлов выполнить `xcodegen generate`.

- `AgentBuilder/Backend/AgentBackend.swift`: протокол, единственное, что знают экраны. `MockBackend` создаётся только в `AgentBuilderApp`.
- Меню «Отладка» (только Debug): сценарии, события мозга, окно со всеми компонентами.
- `AgentBuilder/DesignSystem/`: цвета, шрифты, состояния, компоненты.
- `AgentBuilder/Brain/`: рендер и состояния мозга. Числа движения собраны в `BrainRenderer.Tuning`.
- `AgentBuilder/Resources/BrainShaders.msl`: шейдеры, собираются при запуске приложения.
- `Tools/generate-brain.sh`: заново строит форму и дорожки (`brain.bin`).
- Замер нагрузки (Debug): `-measure YES` держит окно поверх остальных и пишет кадры в секунду в stderr.
- Кадр в PNG без окна (Debug): параметры описаны в `BrainSnapshot.swift`.

## Языки

Русский и английский, переключаются в «Настройках» без перезапуска. Строки лежат в `AgentBuilder/Resources/Localizable.xcstrings`.
В экранах пиши обычный `Text("…")`, в моделях, меню и окнах подтверждения `L("…")`. Тексты тестовых данных отдельно, в `Backend/MockText.swift`.
После новых строк: `./run.sh build && python3 Tools/check-strings.py` покажет, чему не хватает перевода.

## Шрифты

Только системные: широкий SF Pro для заголовков и чисел, обычный для текста, SF Mono для данных. Всё в `DesignSystem/Theme.swift`.

## Подключения

Токены не сохраняются и никуда не отправляются. Чтобы увидеть отказ, введи вместо токена `wrong`.
