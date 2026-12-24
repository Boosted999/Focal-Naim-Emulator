[한국어](README.md) | [English](README.en.md) | [日本語](README.ja.md) | [Français](README.fr.md) | **Deutsch**

# Focal & Naim Portable (Bathys OG PC Control)

> [!WARNING]
> **Beta-Version (`v0.1.2 Beta`)**
> - **Inoffizielles Tool · Haftungsausschluss**: Unabhängiges, inoffizielles Projekt ohne Verbindung zu Focal oder Naim, bereitgestellt **wie besehen (AS-IS)** ohne Gewährleistung. Die Nutzung erfolgt auf eigene Gefahr (Use at your own risk).
> - **Kein schnelles Mehrfachklicken**: Durch den Android-Emulator + BLE-Relay und die Rückbestätigung des Bathys (Senden → Bestätigung → Statusabruf) entsteht eine leichte Eingabeverzögerung. **Drücken Sie LED-, ANC- und EQ-Tasten nicht hektisch hintereinander, sondern lassen Sie ca. 0,5–1 Sekunde Pause dazwischen.**
> - **Empfohlenes Bluetooth-Setup**: **Bluetooth 5.0+** empfohlen. Bei kompakten USB-Bluetooth-Dongles (z. B. Realtek RTL8761B) empfiehlt sich ein **Front-USB-2.0-Anschluss (schwarz)**, um 2,4-GHz-Störungen durch USB 3.0 zu vermeiden.

Steuern Sie Ihren **Focal Bathys (OG)** unter Windows mit der offiziellen **Focal & Naim** Android-App über das normale Windows-Bluetooth Ihres PCs (integriert oder regulärer USB-BT-Adapter, BLE) — **ohne WinUSB-Treiberwechsel und ohne speziellen Emulator-Passthrough-Dongle**.

- **Ungestörte BTD 600- / PC-Audiowiedergabe**: Akkustand, aktiver Codec (`aptX Adaptive`), 5-Band-EQ, ANC-Modi, LED und Mimi Sound Personalization lassen sich ohne Knistern durch Classic-Bluetooth-Multipoint steuern.
- **100 % isoliert in einem Ordner**: Alle Laufzeitkomponenten (Temurin JRE 21, Python 3.13, Android SDK/Emulator, AVD) werden ausschließlich in `.runtime\` abgelegt. Keine Einträge in der Windows-Registry oder unter **Installierte Apps / Programme und Features**.
- **Sicherheitsschutz für die Hardware**: Schreibbefehle für Firmware-Updates (DFU `0x0640`–`0x064F`) werden im Relay blockiert, um ein Versehen oder ein Brick-Risiko auszuschließen. **Führen Sie Firmware-Updates immer über die offizielle Smartphone-App durch.**

---

## Systemvoraussetzungen
- **Windows 10 / 11 (64-Bit)**
- **Reiner ASCII-Installationspfad ohne Umlaute oder Sonderzeichen** (z. B. `C:\FocalNaim` oder `D:\FocalNaim` — Umlaute wie `ä/ö/ü/ß` oder Sonderzeichen im Pfad können den Android-Emulator blockieren)
- **Windows-Hypervisor-Plattform (WHPX)** aktiviert und BIOS-Virtualisierung (`Intel VT-x` / `AMD-V`) eingeschaltet
- **Standardmäßiger Windows-Bluetooth-Adapter** (integriert oder normaler USB-BT-Dongle — reine Audio-Dongles wie der Sennheiser BTD 600 erscheinen als USB-Soundkarte und nicht als Windows-Bluetooth-Adapter; ein separates Standard-Bluetooth-Modul wird daher benötigt)
- Ca. **8–10 GB** freier Speicherplatz

---

## Schnellstart (3 Schritte)

1. **In einen reinen ASCII-Ordner (z. B. `C:\FocalNaim`) entpacken und `Setup-FirstTime.cmd` starten (einmalig)**
   - Enthält der Pfad Umlaute oder andere Nicht-ASCII-Zeichen, bricht das Setup mit einem klaren Hinweis ab.
   - Lädt Temurin JRE 21, Python 3.13 (`bumble` & `bleak`), Android SDK/Emulator, portables `scrcpy` (ruckelfreie WASAPI-Audioweiterleitung) sowie ein sauberes Android-35-Image mit Google Play in `.runtime\` herunter.
   - Dauert je nach Internetverbindung ca. **2–5 Minuten** (temporäre Download-Dateien werden anschließend automatisch gelöscht).
   - Erstellt die Verknüpfungen **`Focal & Naim`** auf dem Desktop und im Programmordner.
2. **Verknüpfung `Focal & Naim` starten**
   - **Bathys VOR dem Start vorbereiten**: Stellen Sie den Schalter zuerst auf **ON (Bluetooth-Modus)** (im USB-DAC-Modus ist Bluetooth deaktiviert) und schalten Sie Bluetooth am Smartphone kurz aus bzw. schließen Sie die mobile Focal & Naim App, damit die einzige BLE-Verbindung frei ist. *(Wird der Bathys erst während des Starts eingeschaltet, kann das Suchfenster verpasst werden.)*
   - Solange die offizielle App noch nicht installiert ist, öffnet der Emulator automatisch die offizielle **Focal & Naim**-Seite im Google Play Store.
   - *Hinweis*: Beim ersten Start kann die Windows-Firewall für `adb.exe` eine Abfrage zeigen. Da `adb.exe` nur lokal über Loopback (`127.0.0.1:5038`) kommuniziert, funktioniert sowohl **Zulassen** als auch **Abbrechen** problemlos.
3. **Google-Play-Anmeldung, Installation und Ersteinrichtung (einmalig)**
   - Beim ersten Start (solange die App noch nicht installiert ist) erscheint ein **kleiner schwebender Mini-Guide** neben dem Emulator. *(Nach der Installation erscheint er nicht mehr.)*
   - ① Melden Sie sich im Google Play Store an, suchen Sie die offizielle App **`Focal & Naim`** und installieren Sie sie.
   - ② Öffnen Sie die App einmal, stimmen Sie den **Bedingungen und der Bluetooth-Berechtigung (Geräte in der Nähe)** zu und wählen Sie **`[Skip]` / `[Use Existing Products]`** bis zum Hauptbildschirm.
   - ③ Schließen Sie anschließend das Emulator-Fenster (`X`) und starten Sie die Desktop-Verknüpfung **`Focal & Naim`** erneut. Ab dem nächsten Start läuft alles automatisch.

---

## Tipps · Verschieben · Deinstallieren
- **Sauber beenden**: Schließen Sie einfach das Emulator-Fenster — das Bluetooth-Relay und der ADB-Server werden automatisch mit beendet.
- **Ordner verschieben**: Emulator schließen, gesamten Ordner (inkl. `.runtime\`) verschieben und einmal **`Setup-Shortcut.cmd`** ausführen, um die Verknüpfungen zu aktualisieren.
- **Restlos deinstallieren**: Löschen Sie diesen Ordner und die Desktop-Verknüpfung `Focal & Naim`. Es bleiben keine Registry-Einträge oder Dateien zurück.
- **Automatischer Neuversuch & Diagnosefenster**: Bei Start- oder BLE-Verbindungsfehlern erfolgt automatisch ein erneuter Versuch. Schlägt auch dieser fehl, öffnet sich ein Diagnosefenster in Ihrer Windows-Sprache (KO/EN/JA/FR/DE) mit Ursache, **empfohlenen Maßnahmen**, Protokoll und **Erneut versuchen**-Schaltfläche.

---

## Hinweise
- Inoffizielles Privatprojekt, bereitgestellt **ohne Gewähr (AS-IS)**.
- **Verifiziertes Gerät**: Derzeit **ausschließlich auf Focal Bathys (OG)** getestet und verifiziert. Andere Focal-/Naim-Produkte (z. B. Bathys MG, Mu-so, Uniti) wurden **nicht** getestet und sind nicht garantiert.
- Nach der Anmeldung enthält `.runtime\avd` Ihre persönlichen Google-Play-/Mimi-Zugangsdaten — **teilen Sie niemals einen bereits eingerichteten Ordner.** Geben Sie nur die sauberen Ausgangsdateien weiter.
- **Mimi Sound Personalization**: Dank portabler `scrcpy`-Audioweiterleitung (unsichtbar im Hintergrund via WASAPI) laufen Mimi-Demo-Audio und Hörtests auf dem PC ruckelfrei; Android-Klicktöne werden automatisch deaktiviert und die Medienlautstärke auf `15/15 (0 dB)` fixiert, sodass die Lautstärke normal über Windows (BTD 600) und den Bathys geregelt wird. Da die emulierte App den Windows-Lautstärkeregler nicht direkt auslesen kann, stellen Sie die Windows-Lautstärke für einen Hörtest am PC auf einen gewohnten, angenehmen Pegel. Für die präziseste Hersteller-Kalibrierung wird empfohlen, den Test einmal in der offiziellen Smartphone-App durchzuführen und das Profil am PC zu laden.
- **Speicherort der EQ-Presets**: Der **aktuell aktive 5-Band-EQ** ist direkt im Bathys gespeichert und wird am PC automatisch geladen. **Benannte Benutzer-Presets** werden hingegen lokal in der jeweiligen App (Smartphone vs. PC) gespeichert und nicht automatisch synchronisiert — legen Sie benötigte Presets bei Bedarf in der PC-App neu an.
- **Limit für gleichzeitige BLE-Verbindungen**: Der physische Bathys erlaubt jeweils nur eine aktive BLE-(GATT-)Verbindung. Ist die offizielle Focal & Naim App auf dem Smartphone gleichzeitig verbunden, kann die PC-Verbindung fehlschlagen — schließen Sie die Smartphone-App oder deaktivieren Sie Bluetooth am Smartphone kurzzeitig während der Steuerung am PC.
- **Firmware-Updates (DFU) blockiert**: Zum Schutz des Kopfhörers sind Firmware-Schreibbefehle (`0x0640`–`0x064F`) im Relay absichtlich blockiert. Führen Sie Firmware-Updates grundsätzlich über die offizielle Smartphone-App durch.
- **Lizenz & Markenrechte**: Die Skripte und der Code dieses Projekts stehen unter der [MIT-Lizenz](LICENSE). Bei der Einrichtung heruntergeladene Open-Source-Komponenten (`scrcpy`, `Bumble`, `Bleak`) unterliegen ihren jeweiligen Lizenzen. Marken, offizielle Apps und Symbole von **Focal**, **Naim**, **Bathys** und **Mimi** gehören den jeweiligen Rechteinhabern.
