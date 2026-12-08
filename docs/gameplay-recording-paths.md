# Где искать записи геймплея в Windows

## Какие источники использует галерея

Pam Punk Studio читает настройки NVIDIA и OBS, запрашивает действующий каталог Xbox Game Bar у Windows и проверяет стандартные папки AMD ReLive, Outplayed, Medal и GeForce NOW. Для NVIDIA Highlights также проверяются `%LOCALAPPDATA%\Temp\Highlights` и `%TEMP%\Highlights`. Папки, добавленные вручную, сохраняются между запусками. [Обнаружение источников](../lib/src/gameplay_recording_sources.dart) · [Сканирование и сохранение папок](../lib/src/gameplay_recording_library.dart)

## Где найти путь, заданный пользователем

### NVIDIA App и GeForce Experience

В установленной NVIDIA App 11.0.9.585 файл `%LOCALAPPDATA%\NVIDIA Corporation\NVIDIA Overlay\GallerySettings.json` имеет два строковых поля в объекте `settings`. NVIDIA описывает настройку места сохранения и временную папку Instant Replay. Имена полей и их значения подтверждены чтением локального файла. [Настройки NVIDIA Overlay](https://www.nvidia.com/en-us/geforce/news/gfecnt/202411/nvidia-app-download-and-features/) · [Примечания к NVIDIA App 11.0.2](https://www.nvidia.com/en-us/software/nvidia-app/release-highlights/#:~:text=Instant%20Replay%20temporary%20recordings)

| Поле JSON | Назначение | Результат локальной проверки |
| --- | --- | --- |
| `settings.currentDirectoryV2` | Корень галереи NVIDIA для сохранённых записей и клипов | `%USERPROFILE%\Videos\NVIDIA`, содержит MP4 в папках игр |
| `settings.tempDirectory` | Корень временных файлов | `%USERPROFILE%\AppData\Local\Temp`, содержит MP4 в подпапке `Highlights` |

В `HKCU\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS` значения `DefaultPathW` и `TempFilePath` на этой установке совпадают с `currentDirectoryV2` и `tempDirectory` соответственно. Оба значения имеют тип `REG_BINARY` и читаются как строки UTF-16LE с завершающим нулём. Эти имена встречались и в GeForce Experience. Для NVIDIA App можно читать JSON и использовать реестр как резервный источник. При расхождении полезно сохранить оба существующих каталога, поскольку в предыдущем месте могут остаться записи. [Наблюдение на GeForce Experience](https://jp.finalfantasyxiv.com/lodestone/character/1642210/blog/1092511/)

Для ярлыка **NVIDIA Highlights** проверять `<tempDirectory>\Highlights` и стандартные пути из текущей галереи. NVIDIA документирует `%TEMP%\Highlights` для временных хайлайтов GeForce Experience. На проверенной версии NVIDIA App клипы также найдены в подпапке `Highlights`, а вариант с перенесённой временной папкой ещё требует проверки. Папка **NVIDIA Gallery** берётся из `currentDirectoryV2` или `DefaultPathW`. Если этих настроек нет, существующая `Videos\NVIDIA` служит запасным кандидатом. Для полного каталога `Temp` ограничиться поиском подпапки `Highlights`. [Руководство GeForce Experience по Highlights](https://www.nvidia.com/en-us/geforce/news/playerunknowns-battlegrounds-pubg-shadowplay-highlights-guide/)

### OBS Studio

В обычной установке читать `%APPDATA%\obs-studio\basic\profiles\*\basic.ini`. Для каждого профиля путь зависит от настроек записи. [Выбор пути в исходниках OBS](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/widgets/OBSBasic_OutputHandler.cpp#L86-L125) · [Значения по умолчанию](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/widgets/OBSBasic.cpp)

| Режим профиля | Поле пути |
| --- | --- |
| `[Output] Mode=Simple` | `[SimpleOutput] FilePath` |
| `[Output] Mode=Advanced` и `[AdvOut] RecType=Standard` | `[AdvOut] RecFilePath` |
| `[Output] Mode=Advanced` и `[AdvOut] RecType=FFmpeg` при `[AdvOut] FFOutputToFile=true` | `[AdvOut] FFFilePath` |

OBS по умолчанию использует режим Simple и системную папку Windows Videos. При выводе FFmpeg по URL локальное поле `FFFilePath` неактивно. Оба проверенных профиля на этом ПК используют режим Simple и указывают на одну папку Windows Videos. INI хранит обратные слеши с экранированием OBS. [Папка Videos в исходниках OBS](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/utility/platform-windows.cpp#L56-L63) · [Формат файла настроек](https://github.com/obsproject/obs-studio/blob/33.0.1/libobs/util/config-file.c#L114-L151)

Replay Buffer в режимах Simple и Advanced Standard сохраняет клипы в папку записи. Папки из неактивных режимов могут содержать старые записи, но OBS заполняет часть этих полей значениями по умолчанию. Использовать такой путь как дополнительный кандидат имеет смысл, когда он отличается от действующего и в нём есть видео. [Replay Buffer в Simple](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/utility/SimpleOutput.cpp#L763-L795) · [Replay Buffer в Advanced Standard](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/utility/AdvancedOutput.cpp#L303-L388)

Переносная установка хранит профили внутри `<корень OBS>\config\obs-studio\basic\profiles`. OBS 33.0.1 в обычном режиме также читает `[Locations] Profiles` из `%APPDATA%\obs-studio\global.ini`. Если заданный корень существует, профили находятся в его подпапке `obs-studio\basic\profiles`. [Portable Mode](https://obsproject.com/kb/portable-mode) · [Выбор корня профилей](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/OBSApp.cpp#L523-L584) · [Путь относительно корня](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/widgets/OBSBasic_Profiles.cpp#L30-L33)

### Xbox Game Bar

Запрашивать действующий каталог Windows через `SHGetKnownFolderPath(FOLDERID_AppCaptures)` с GUID `{EDC0FE71-98D8-4F4A-B920-C8DC133CB165}`. Вызов с флагами `0` учитывает перенаправление папки. На этом ПК он вернул существующую `%USERPROFILE%\Videos\Captures`. Стандартный путь при отсутствии перенаправления — `Captures` в системной папке Videos. [Записи Xbox Game Bar](https://support.microsoft.com/en-us/accessibility/windows/use-a-screen-reader-to-record-your-screen-with-xbox-game-bar) · [Windows Shell API](https://learn.microsoft.com/en-us/windows/win32/api/shlobj_core/nf-shlobj_core-shgetknownfolderpath) · [GUID в Windows SDK](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/KnownFolders.h#L1643-L1644)

### Steam Game Recording

Путь для фоновых записей задаётся в **Steam → Settings → Game Recording**. На этом ПК корень клиента удалось получить из `HKLM\SOFTWARE\WOW6432Node\Valve\Steam`, значение `InstallPath`. Каталог `<Steam>\userdata\<id>\gamerecordings` содержит данные таймлайна. В интерфейсе установленного клиента обнаружены имена `gamerecording_background_path` и `gamerecording_export_directory`. Где эти значения сохраняются после ручного выбора пути, пока не подтверждено. В проверенных `config.vdf` и `localconfig.vdf` их нет. Valve хранит исходные записи вместе с таймлайном, а обычный MP4 появляется при экспорте клипа в выбранную папку. Для галереи нужен путь экспорта или папка, добавленная вручную. [Справка Steam Game Recording](https://help.steampowered.com/en/faqs/view/23B7-49AD-4A28-9590)

## Другие программы захвата

- **AMD Software: Adrenalin / ReLive.** `Record & Stream Settings → Media Save Location` задаёт папку записей и сохранённых Instant Replay. Документированный стандартный путь — `%USERPROFILE%\Videos\Radeon ReLive`. Значение `CaptureFileOutput` в `HKCU\Software\AMD\DVR` известно по Adrenalin 22.11.1. Чтение текущих версий требует проверки. [AMD](https://www.amd.com/en/resources/support-articles/faqs/DH3-023.html) · [Отчёт с настройкой реестра в 22.11.1](https://www.reddit.com/r/AMDHelp/comments/z3rfvj/amd_adrenalin_software_crashes_forced_closesudden/)
- **Outplayed.** Папка **Settings → Storage → Media folder** создаётся после первой записи. Стандартный путь — `%USERPROFILE%\Videos\Overwolf\Outplayed`. Поле локального конфига для перенесённой папки пока не подтверждено. [Overwolf](https://support.overwolf.com/support/solutions/articles/9000284659-how-to-use-outplayed#How-to-set-up-the-Media-folder)
- **Medal.** Путь задаётся в **Settings → PC Storage → Capture Folder Location**. В документации приведён `C:\Medal` с подкаталогом `Clips`. Сотрудник поддержки указывает `%APPDATA%\Medal\store\settings.json` как файл настроек. Ключ папки захвата пока не подтверждён. [Medal Support](https://support.medal.tv/support/solutions/articles/48001275457) · [Ответ сотрудника поддержки о файле настроек](https://www.reddit.com/r/MedalTV/comments/1p0lw8w/problems_recording_hollow_knight/)
- **GeForce NOW.** Стандартный путь на Windows — `%USERPROFILE%\Videos\NVIDIA\GeForce NOW\<игра>`. В отдельных установках наблюдали `%LOCALAPPDATA%\NVIDIA Corporation\GeForceNOW\Share\GallerySettings.json` с полем `settings.currentDirectoryV2`. Чтение этого поля требует проверки на установленном клиенте GeForce NOW. [NVIDIA Support](https://nvidia.custhelp.com/app/answers/detail/a_id/4816) · [Наблюдение о файле настроек](https://www.reddit.com/r/GeForceNOW/comments/187qqfd/changing_gallery_storage_location/)
- **SteelSeries Moments.** Путь виден в **GG → Settings → Moments → Clip Settings → Storage Location**. SteelSeries рекомендует экспортировать клипы для просмотра вне приложения. Поле локального конфига для ярлыка пока не подтверждено. [SteelSeries Support](https://support.steelseries.com/hc/en-us/articles/24542109368973-Getting-to-know-Moments)

## Как отображаются записи

При запуске галерея сканирует источники и показывает все секции после загрузки. Для каждого уникального каталога с записями она выводит названия источников и кнопку открытия в Проводнике. Если два источника вложены друг в друга, записи закрепляются за ближайшим каталогом. Папка экспорта Pam Punk Studio и её подпапки исключены при сканировании. Записи в секциях и сами секции сортируются от новых к старым по времени изменения файла. [Сканирование и сортировка](../lib/src/gameplay_recording_library.dart) · [Галерея](../lib/src/highlights_gallery.dart)
