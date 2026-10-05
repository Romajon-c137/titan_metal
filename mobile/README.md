# Titan Metal — Flutter клиент

Рабочий клиент Django API `https://api.nerj.glasscenter.kg`. Демо-backend используется только в тестах. Входить нужно действующей учётной записью организации; старые демо-пароли не относятся к серверу.

## Сборка на Mac и установка на iPhone

В репозитории уже есть `ios/`, Podfile, разрешения камеры, фото, микрофона и геолокации. Минимальная версия iOS — 13. Bundle ID — `kg.glasscenter.customMessenger`.

Один раз установите полный Xcode из App Store, запустите его и установите предложенные компоненты iOS. При необходимости выберите Xcode:

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
```

Для воспроизводимости используйте Flutter **3.24.5 / Dart 3.5.4** — именно этой версией проверен код и создан iOS-проект. Установка SDK: https://docs.flutter.dev/install/archive. CocoaPods: `brew install cocoapods`, если Homebrew уже установлен. Совместимость этого старого Flutter с вашим Xcode и iPhone пока не проверена: если потребуется обновление Flutter, обновляйте зависимости отдельно и повторите проверки, не удаляя lockfile.

После клонирования, из корня репозитория:

```bash
cd mobile && bash scripts/ios.sh prepare
```

Откроется Xcode. В **Runner → Signing & Capabilities** выберите вашу **Team** (Apple ID добавляется в Xcode → Settings → Accounts). Automatic signing оставьте включённым. Если Apple сообщает, что Bundle ID занят, смените его на уникальный в Runner. Эти персональные настройки невозможно подготовить на Windows без вашей учётной записи Apple.

Подключите iPhone кабелем, подтвердите доверие Mac и включите **Settings → Privacy & Security → Developer Mode** на телефоне. Возьмите ID телефона из вывода `flutter devices` и выполните:

```bash
bash scripts/ios.sh run DEVICE_ID
```

Скрипт соберёт release и установит приложение на выбранный iPhone. Сборка подключается к рабочему API. Для первого входа может понадобиться подтверждение нового устройства через WhatsApp.

## Дополнительные команды

```bash
bash scripts/ios.sh check  # анализ, тесты, сборка iOS без подписи
bash scripts/ios.sh ipa    # development IPA при настроенной подписи
```

IPA появляется в `build/ios/ipa/`. Возможность экспорта зависит от вашей Apple Team и provisioning profile; для обычного личного телефона предпочтительнее команда `run`. Персональная Team, сертификаты и ключи в репозиторий не включены. При Personal Team Apple ограничивает срок действия установки.

## Проверки и ограничения

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-fatal-infos
flutter test
```

Замечания анализатора уровня info сейчас относятся к оформлению; ошибки и warnings остаются блокирующими. iOS-сборка требует проверки на Mac: на Windows можно проверить Dart и Flutter тесты, но не Xcode, CocoaPods и подпись.

Звонки через PortSIP поддерживаются только Android native bridge. На iOS эта кнопка скрыта; подключение iOS PortSIP — отдельная работа. Текстовые чаты, медиа, заказы и прочий Dart-код включены в iOS-сборку; камеру, голосовые, геолокацию, файлы и повторный вход после перезапуска проверьте на реальном телефоне.

Официальные инструкции: https://docs.flutter.dev/platform-integration/ios/setup и https://docs.flutter.dev/deployment/ios.
