# English

**Back in Service Community Expansion & SDK**

An unofficial community project – it is not connected with the developer or the publisher of the game and is not endorsed by them.

## Requirements

- Windows 10/11.
- Microsoft Visual C++ (x64) for UE4SS. You most likely have it already; when it is missing, the launcher says so and offers the download from Microsoft.
- An internet connection for the first installation. It is used to download UE4SS, everything else is in the package. Some sounds are played directly from the internet, and their server sees your IP address while they play.

Python is a part of the package and does not affect any other Python on the computer. The binary files of UE4SS are not included.

## Installation and start

1. Extract the whole ZIP anywhere.
2. Close Back in Service and start `BackInServiceSDK.exe`.
3. Press **Install and play**. The launcher gets everything ready and starts the game. This also saves the SDK to `%LOCALAPPDATA%\Programs\BackInServiceSDK`, so you can delete the extracted folder afterwards.
4. Next time start the game from Steam as usual, or with the button **Play** in the launcher. The SDK starts by itself in the background and ends with the game. You will find the launcher window in the Start menu.

During the first installation the application downloads the official UE4SS v4.0.0 and checks its SHA-256.

The main menu of the game has the item **Community Expansion & SDK**. From there you open the dashboard and download a new version of the SDK and its scripts. The new version is put in place after you close the game, or at once with the button **Restart the game and finish**. When it does not start, the previous one comes back.

Everything else is in the expert mode, which you switch on at the bottom right. It shows the folder of the game it installs into, and when it finds another version of UE4SS in the game, it offers to reinstall it. When the game is running but the SDK has not loaded in it, the launcher says why and what to do about it.

The game has to be closed before installing, updating and uninstalling. After the installation you can start the telemetry web server, the dashboard and the multiplayer relay/client in the expert mode.

If you are going to host multiplayer, press **Allow in firewall** in the expert mode. It creates Windows Firewall rules for the chosen ports of the relay and the client, and Windows asks for administrator rights. The same button removes them again.

The launcher remembers the addresses, ports, nickname and options in `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (or in `BIS_TELEMETRY_HOME` when it is set). The settings are outside the release folder, and replacing that folder does not delete them. The multiplayer client does not connect by itself when the launcher starts.

## Contents of the package

The package contains the launcher, the icon of the application, Python (its licence is in `runtime\LICENSE.txt`), the SDK application, the dashboard files, the map data and the mods `BisTelemetry` and `BisGhost`. It does not contain tests, development analyses, examples, the source mapping of properties or the Python cache.

Map data: stations and lines © OpenStreetMap contributors, ODbL 1.0 (Metroteca). The tracks of the game and the station IDs come from live reading of Back in Service.

# Deutsch

**Back in Service Community-Erweiterung & SDK**

Ein inoffizielles Community-Projekt – es steht in keiner Verbindung zum Entwickler oder Publisher des Spiels und ist nicht von ihnen genehmigt.

## Voraussetzungen

- Windows 10/11.
- Microsoft Visual C++ (x64) für UE4SS. Meistens hast du es schon auf dem Computer; wenn es fehlt, sagt es dir der Launcher und bietet den Download von Microsoft an.
- Eine Internetverbindung bei der ersten Installation. Heruntergeladen wird dabei UE4SS, alles andere ist im Paket. Einige Töne werden direkt aus dem Internet abgespielt, dabei sieht ihr Server deine IP-Adresse.

Python ist im Paket enthalten und beeinflusst kein anderes Python auf dem Computer. Die Binärdateien von UE4SS sind nicht enthalten.

## Installation und Start

1. Entpacke das ganze ZIP in einen beliebigen Ordner.
2. Schließ Back in Service und starte `BackInServiceSDK.exe`.
3. Drück **Installieren und spielen**. Der Launcher bereitet alles vor und startet das Spiel. Dabei wird das SDK in `%LOCALAPPDATA%\Programs\BackInServiceSDK` gespeichert, den entpackten Ordner kannst du danach löschen.
4. Beim nächsten Mal startest du das Spiel wie gewohnt über Steam oder im Launcher mit der Schaltfläche **Spielen**. Das SDK startet von selbst im Hintergrund und endet mit dem Spiel. Das Fenster des Launchers findest du im Startmenü.

Bei der ersten Installation lädt die Anwendung das offizielle UE4SS v4.0.0 herunter und prüft seine SHA-256.

Im Hauptmenü des Spiels gibt es den Punkt **Community-Erweiterung & SDK**. Von dort öffnest du das Dashboard und lädst eine neue Version des SDK und der Skripte herunter. Die neue Version wird nach dem Schließen des Spiels eingesetzt, oder sofort mit der Schaltfläche **Spiel neu starten**. Wenn sie nicht startet, kommt die vorherige zurück.

Alles andere ist im Expertenmodus, den du unten rechts einschaltest. Er zeigt den Ordner des Spiels, in den installiert wird, und bietet die Neuinstallation an, wenn er im Spiel eine andere Version von UE4SS findet. Wenn das Spiel läuft, das SDK darin aber nicht geladen wurde, nennt der Launcher den Grund und was du tun kannst.

Vor der Installation, Aktualisierung und Deinstallation muss das Spiel geschlossen sein. Nach der Installation kannst du im Expertenmodus den Telemetrie-Webserver, das Dashboard und Relay/Client für den Multiplayer starten.

Wenn du Multiplayer hosten willst, drück im Expertenmodus **In Firewall erlauben**. Das erstellt Regeln der Windows-Firewall für die gewählten Ports von Relay und Client, und Windows fragt dabei nach Administratorrechten. Mit derselben Schaltfläche entfernst du sie wieder.

Der Launcher merkt sich Adressen, Ports, Spitznamen und Optionen in `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (oder in `BIS_TELEMETRY_HOME`, wenn es gesetzt ist). Die Einstellungen liegen außerhalb des Release-Ordners und bleiben erhalten, wenn du ihn überschreibst. Der Multiplayer-Client verbindet sich nach dem Start des Launchers nicht von selbst.

## Inhalt des Pakets

Das Paket enthält den Launcher, das Symbol der Anwendung, Python (die Lizenz steht in `runtime\LICENSE.txt`), die SDK-Anwendung, die Dateien des Dashboards, die Kartendaten und die Mods `BisTelemetry` und `BisGhost`. Es enthält keine Tests, Entwicklungsanalysen, Beispiele, keine Quellzuordnung der Eigenschaften und keinen Python-Cache.

Kartendaten: Stationen und Linien © OpenStreetMap contributors, ODbL 1.0 (Metroteca). Die Gleise des Spiels und die IDs der Stationen stammen aus dem laufenden Spiel Back in Service.

# Русский

**Back in Service: дополнение от сообщества и SDK**

Неофициальный проект сообщества: он не связан с разработчиком или издателем игры и не одобрен ими.

## Требования

- Windows 10/11.
- Microsoft Visual C++ (x64) для UE4SS. Скорее всего, он у вас уже есть; если его нет, лаунчер сообщит об этом и предложит скачать его с сайта Microsoft.
- Подключение к интернету при первой установке. При ней скачивается UE4SS, всё остальное есть в пакете. Некоторые звуки воспроизводятся прямо из интернета, и их сервер при этом видит IP-адрес игрока.

Python входит в пакет и не влияет на другой Python на компьютере. Двоичные файлы UE4SS в пакет не входят.

## Установка и запуск

1. Распакуйте весь ZIP в любую папку.
2. Закройте игру Back in Service и запустите `BackInServiceSDK.exe`.
3. Нажмите **Установить и играть**. Лаунчер всё подготовит и запустит игру. При этом SDK сохранится в `%LOCALAPPDATA%\Programs\BackInServiceSDK`, так что распакованную папку потом можно удалить.
4. В следующий раз запустите игру как обычно через Steam или кнопкой **Играть** в лаунчере. SDK включится сам в фоне и завершится вместе с игрой. Окно лаунчера вы найдёте в меню «Пуск».

При первой установке приложение скачивает официальный UE4SS v4.0.0 и проверяет его SHA-256.

В главном меню игры есть пункт **Дополнение от сообщества и SDK**. Из него можно открыть dashboard и скачать новую версию SDK и скриптов. Новая версия заменит старую после закрытия игры или сразу по кнопке **Перезапустить и завершить**. Если она не запустится, вернётся предыдущая.

Всё остальное находится в режиме эксперта, он включается справа внизу. Там видна папка игры, в которую выполняется установка, а если в игре найдётся другая версия UE4SS, лаунчер предложит переустановить её. Если игра запущена, а SDK в ней не загрузился, лаунчер напишет причину и что делать.

Перед установкой, обновлением и удалением игру нужно закрыть. После установки в режиме эксперта можно запустить веб-сервер телеметрии, dashboard и relay/клиент мультиплеера.

Если вы будете хостом мультиплеера, нажмите в режиме эксперта **Разрешить в брандмауэре**. Он создаст правила брандмауэра Windows для выбранных портов relay и клиента, а Windows запросит права администратора. Той же кнопкой их можно убрать.

Лаунчер запоминает адреса, порты, ник и настройки в `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (или в `BIS_TELEMETRY_HOME`, если она задана). Настройки хранятся вне папки релиза, и её перезапись их не удалит. Клиент мультиплеера после запуска лаунчера не подключается сам.

## Содержимое пакета

Пакет содержит лаунчер, значок приложения, Python (лицензия в `runtime\LICENSE.txt`), приложение SDK, файлы dashboard, данные карты и моды `BisTelemetry` и `BisGhost`. В нём нет тестов, материалов разработки, примеров, исходного сопоставления свойств и кэша Python.

Данные карты: станции и линии © OpenStreetMap contributors, ODbL 1.0 (Metroteca). Пути в игре и ID станций получены чтением запущенной игры Back in Service.

# Українська

**Back in Service: доповнення від спільноти та SDK**

Неофіційний проєкт спільноти: він не пов'язаний із розробником чи видавцем гри та не схвалений ними.

## Вимоги

- Windows 10/11.
- Microsoft Visual C++ (x64) для UE4SS. Найімовірніше, він у вас уже є; якщо його немає, лаунчер повідомить про це та запропонує завантажити його з сайту Microsoft.
- Підключення до інтернету під час першого встановлення. Під час нього завантажується UE4SS, усе інше є в пакеті. Деякі звуки відтворюються прямо з інтернету, і їхній сервер при цьому бачить IP-адресу гравця.

Python входить до пакета й не впливає на інший Python на комп'ютері. Двійкові файли UE4SS до пакета не входять.

## Встановлення та запуск

1. Розпакуйте весь ZIP у будь-яку папку.
2. Закрийте гру Back in Service і запустіть `BackInServiceSDK.exe`.
3. Натисніть **Встановити та грати**. Лаунчер усе підготує й запустить гру. При цьому SDK збережеться в `%LOCALAPPDATA%\Programs\BackInServiceSDK`, тож розпаковану папку потім можна видалити.
4. Наступного разу запустіть гру як зазвичай через Steam або кнопкою **Грати** в лаунчері. SDK увімкнеться сам у фоні та завершиться разом із грою. Вікно лаунчера ви знайдете в меню «Пуск».

Під час першого встановлення застосунок завантажує офіційний UE4SS v4.0.0 і перевіряє його SHA-256.

У головному меню гри є пункт **Доповнення від спільноти та SDK**. З нього можна відкрити dashboard і завантажити нову версію SDK та скриптів. Нова версія замінить стару після закриття гри або одразу кнопкою **Перезапустити й завершити**. Якщо вона не запуститься, повернеться попередня.

Усе інше є в режимі експерта, він вмикається праворуч унизу. Там видно папку гри, у яку виконується встановлення, а якщо у грі знайдеться інша версія UE4SS, лаунчер запропонує перевстановити її. Якщо гра запущена, а SDK у ній не завантажився, лаунчер напише причину та що робити.

Перед встановленням, оновленням і видаленням гру потрібно закрити. Після встановлення в режимі експерта можна запустити вебсервер телеметрії, dashboard і relay/клієнт мультиплеєра.

Якщо ви будете хостом мультиплеєра, натисніть у режимі експерта **Дозволити у брандмауері**. Він створить правила брандмауера Windows для вибраних портів relay і клієнта, а Windows запитає права адміністратора. Тією самою кнопкою їх можна прибрати.

Лаунчер запам'ятовує адреси, порти, нікнейм і налаштування в `%LOCALAPPDATA%\BackInServiceSDK\launcher-settings.json` (або в `BIS_TELEMETRY_HOME`, якщо її задано). Налаштування зберігаються поза папкою релізу, і її перезапис їх не видалить. Клієнт мультиплеєра після запуску лаунчера не підключається сам.

## Вміст пакета

Пакет містить лаунчер, значок застосунку, Python (ліцензія в `runtime\LICENSE.txt`), застосунок SDK, файли dashboard, дані карти та моди `BisTelemetry` і `BisGhost`. У ньому немає тестів, матеріалів розробки, прикладів, вихідного зіставлення властивостей і кешу Python.

Дані карти: станції та лінії © OpenStreetMap contributors, ODbL 1.0 (Metroteca). Колії у грі та ID станцій отримано читанням запущеної гри Back in Service.
