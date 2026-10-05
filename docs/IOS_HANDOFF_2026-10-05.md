# Подготовка iOS — 2026-10-05

## Исправлено

- Отсутствовал iOS host-проект. Создан стандартный Swift Runner Flutter 3.24.5; iOS target 13.0, Bundle ID kg.glasscenter.customMessenger.
- Добавлены Podfile и подключения CocoaPods xcconfig; geolocator настроен только для разрешения When In Use.
- Добавлены описания разрешений камеры, фототеки, микрофона и местоположения. Без них вызовы соответствующих плагинов на iOS могли завершать приложение.
- Android-only PortSIP action скрыт на iOS; прямой вызов защищён от отсутствующего native bridge. Регрессионный тест проверяет iOS и сохранение Android-сценариев.
- Старые README про fake-backend заменены актуальными инструкциями для реального API.
- Скрипт mobile/scripts/ios.sh проверяет macOS/Xcode/Flutter/CocoaPods, устанавливает зависимости по lockfile и поддерживает prepare, run, check, ipa.
- Три analyzer warnings в тестах устранены (неиспользуемый импорт и неуказанные generic types).
- Временные deliverables, deploy-архивы, локальные SQLite и UI-диагностика исключены из Git. Файлы сохранены локально. В deliverables есть CSV с SIP-учётными данными, поэтому эта папка целиком исключена.

## Проверки

- Flutter 3.24.5, Dart 3.5.4.
- flutter pub get --enforce-lockfile — успешно.
- flutter test — 44 теста прошли.
- flutter analyze --no-fatal-infos — exit 0; 151 info, 0 warnings/errors. Обычный flutter analyze продолжает возвращать ненулевой код из-за накопленных info; они не скрыты в analysis_options.yaml.
- git diff --check — успешно.
- bash -n mobile/scripts/ios.sh — успешно через Git Bash.
- XML Info.plist/AppFrameworkInfo.plist читается; исключение локальных секретных и временных файлов подтверждено git check-ignore.

## Что остаётся непроверенным

Xcode, pod install, нативная iOS-сборка, подпись и работа плагинов на телефоне здесь не проверены: среда Windows. На Mac выполнить check, выбрать Apple Team и затем run. SDK старый; совместимость Flutter 3.24.5 с установленным Xcode и версией iOS необходимо подтвердить. Для нового Xcode может понадобиться отдельная миграция Flutter/зависимостей.

Иконка iOS пока стандартная Flutter. Для App Store требуется заменить её брендовой и отдельно подготовить публикацию; эта задача нацелена на личную установку на телефон.

PortSIP native bridge на iOS отсутствует; звонки через него требуют отдельной реализации. Остальные сценарии следует проверить на устройстве: вход, сохранение сессии после перезапуска, фото, голосовое, местоположение, загрузка файла, заказ и завершение работы.

Ruff backend сейчас не проходит (в том числе imports, длины строк, Django conventions и exception chaining). Backend не изменялся в этой подготовке. Полные pytest/mypy/migrations checks не запускались: Docker Desktop engine недоступен. Этот отчёт не утверждает готовность backend по его полному Definition of Done.

## Передача через Git

Репозиторий находится во вложенной папке custom-messenger-claude-handoff. В родительской папке git обнаруживает другой репозиторий Desktop — команды выполнять только внутри данного проекта.

В дереве уже было много незакоммиченных изменений и новых исходников backend/mobile/ops. Они сохранены. Коммит и push не выполнялись. Для передачи всего текущего состояния после просмотра diff:

```bash
git status --short
git diff --stat
git add .
git diff --cached --stat
git commit -m "Prepare Titan Metal CRM and iOS handoff"
git push origin HEAD
```

На Mac клонировать origin https://github.com/Romajon-c137/nerj_claude.git и следовать mobile/README.md. Если изменения отправлены в другую ветку, переключиться на неё перед сборкой.

Официальные инструкции: https://docs.flutter.dev/platform-integration/ios/setup и https://docs.flutter.dev/deployment/ios.
