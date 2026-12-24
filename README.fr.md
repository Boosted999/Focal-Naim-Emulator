[한국어](README.md) | [English](README.en.md) | [日本語](README.ja.md) | **Français** | [Deutsch](README.de.md)

# Focal & Naim Portable (Bathys OG PC Control)

> [!WARNING]
> **Version Bêta (`v0.1.2 Beta`)**
> - **Outil non officiel · Avertissement** : projet indépendant non affilié à Focal ou Naim, fourni **en l’état (AS-IS)** sans garantie. L’utilisation se fait à vos propres risques et sous votre seule responsabilité.
> - **Évitez les appuis répétés rapides** : en raison du passage par l’émulateur Android + relais BLE et de la confirmation aller-retour du Bathys (écriture → accusé → rafraîchissement), une légère latence existe. **Évitez d’appuyer frénétiquement sur les boutons LED / ANC / EQ — laissez environ 0,5 à 1 seconde entre chaque appui.**
> - **Bluetooth recommandé** : **Bluetooth 5.0+** recommandé. Avec un mini dongle USB Bluetooth (ex. Realtek RTL8761B), privilégiez un **port USB 2.0 (noir) en façade** pour éviter les interférences 2,4 GHz de l’USB 3.0.

Utilisez l’application Android officielle **Focal & Naim** sur Windows pour piloter votre casque **Focal Bathys (OG)** via le Bluetooth Windows standard de votre PC (intégré ou adaptateur USB générique, BLE) — **sans changement de pilote WinUSB ni dongle passthrough dédié à l’émulateur**.

- **Lecture audio BTD 600 / PC préservée** : consultez la batterie et le codec actif (`aptX Adaptive`), réglez l’égaliseur 5 bandes, les modes ANC, la LED et la personnalisation sonore Mimi, sans les grésillements liés au multipoint Bluetooth Classic.
- **100 % autonome dans un seul dossier** : tous les environnements (Temurin JRE 21, Python 3.13, SDK/émulateur Android, AVD) sont installés uniquement dans `.runtime\`. Aucune écriture dans le registre Windows ni dans **Applications installées / Ajouter ou supprimer des programmes**.
- **Protection matérielle** : les commandes d’écriture de mise à jour du firmware (DFU `0x0640`–`0x064F`) sont bloquées par le relais pour éviter tout risque de blocage. **Effectuez toujours les mises à jour du firmware depuis l’application mobile officielle.**

---

## Configuration requise
- **Windows 10 / 11 (64 bits)**
- **Chemin d’installation sans accents ni caractères spéciaux** (ex. `C:\FocalNaim` ou `D:\FocalNaim` — un dossier contenant des accents comme `Téléchargements` ou un nom d’utilisateur accentué peut empêcher l’émulateur Android de démarrer)
- **Plateforme de l’hyperviseur Windows (WHPX)** activée et virtualisation BIOS (`Intel VT-x` / `AMD-V`) activée
- **Adaptateur Bluetooth Windows standard** (intégré ou dongle USB générique — un dongle purement audio comme le Sennheiser BTD 600 est vu comme une carte son USB et non comme un adaptateur Bluetooth Windows ; une radio Bluetooth classique distincte reste donc nécessaire)
- Environ **8 à 10 Go** d’espace disque libre

---

## Démarrage rapide (3 étapes)

1. **Décompressez dans un dossier sans accents (ex. `C:\FocalNaim`) puis double-cliquez sur `Setup-FirstTime.cmd` (une seule fois)**
   - Si le dossier contient des caractères accentués ou non ASCII, l’assistant s’arrête proprement et vous invite à le déplacer d’abord.
   - Télécharge et installe Temurin JRE 21, Python 3.13 (`bumble` et `bleak`), le SDK/émulateur Android, `scrcpy` portable (relais audio WASAPI sans coupures) et une image Android 35 avec Google Play dans `.runtime\`.
   - Durée : environ **2 à 5 minutes** selon la connexion internet (les archives temporaires sont automatiquement supprimées à la fin).
   - Crée les raccourcis **`Focal & Naim`** sur le Bureau et dans le dossier.
2. **Lancez le raccourci `Focal & Naim`**
   - **Préparez le Bathys AVANT de lancer le raccourci** : passez le commutateur sur **ON (mode Bluetooth)** (le Bluetooth est coupé en mode USB-DAC), et désactivez temporairement le Bluetooth du smartphone ou fermez l’application mobile Focal & Naim afin de libérer la connexion BLE unique. *(Allumer le casque en cours de démarrage peut faire manquer la détection initiale.)*
   - Au premier lancement (tant que l’application officielle n’est pas installée), l’émulateur ouvre automatiquement la page officielle **Focal & Naim** sur Google Play.
   - *Remarque* : le pare-feu Windows peut afficher une alerte pour `adb.exe` au premier lancement. Celui-ci communique uniquement en local (`127.0.0.1:5038`) : cliquer sur **Autoriser** ou **Annuler** fonctionne tout aussi bien.
3. **Connexion Google Play, installation et première ouverture (une seule fois)**
   - Au premier lancement (tant que l’application n’est pas installée), un **mini-guide flottant** s’ouvre à côté de l’émulateur. *(Il ne réapparaît plus une fois l’application installée.)*
   - ① Connectez-vous au Google Play Store, puis recherchez et installez l’application officielle **`Focal & Naim`**.
   - ② Ouvrez l’application une fois, acceptez les **conditions et l’autorisation Bluetooth (appareils à proximité)**, puis sélectionnez **`[Skip]` / `[Use Existing Products]`** jusqu’à l’écran principal.
   - ③ Fermez ensuite la fenêtre de l’émulateur (`X`) et relancez le raccourci **`Focal & Naim`** du Bureau. Les démarrages suivants sont entièrement automatiques.

---

## Utilisation · Déplacement · Désinstallation
- **Fermer proprement** : fermez simplement la fenêtre de l’émulateur Android — le relais Bluetooth et le serveur ADB s’arrêtent automatiquement.
- **Déplacer le dossier** : fermez l’émulateur, déplacez tout le dossier (avec `.runtime\`), puis lancez **`Setup-Shortcut.cmd`** une fois pour mettre à jour les raccourcis.
- **Désinstallation complète** : supprimez ce dossier et le raccourci `Focal & Naim` du Bureau. Aucun résidu dans le registre ni ailleurs sur le PC.
- **Nouvelle tentative automatique et fenêtre de diagnostic** : en cas d’échec au démarrage ou lors d’une communication BLE, le lanceur réessaie automatiquement une fois. Si le problème persiste, une fenêtre adaptée à la langue de Windows (KO/EN/JA/FR/DE) affiche le diagnostic, les **actions recommandées**, le journal détaillé et un bouton **Réessayer**.

---

## Remarques
- Outil personnel non officiel, fourni **en l’état (AS-IS)** et sans garantie.
- **Appareil vérifié** : testé et validé **uniquement sur Focal Bathys (OG)**. Les autres produits Focal / Naim (Bathys MG, Mu-so, Uniti, etc.) n’ont **pas** été testés et leur compatibilité n’est pas garantie.
- Une fois connecté, `.runtime\avd` contient vos identifiants Google Play / Mimi : **ne partagez jamais un dossier déjà configuré.** Partagez uniquement les fichiers d’origine propres.
- **Personnalisation sonore Mimi** : le relais audio portable `scrcpy` (WASAPI en arrière-plan, sans fenêtre) permet une lecture de démonstration et des tests auditifs sans coupures sur PC, avec les sons de clic Android désactivés et le volume média fixé à `15/15 (0 dB)` pour un réglage naturel via Windows (BTD 600) et le Bathys. L’application émulée ne pouvant pas lire directement le curseur de volume Windows, laissez le volume Windows à un niveau d’écoute habituel confortable lors d’un test sur PC. Pour un calibrage de référence optimal, il reste recommandé d’effectuer le test une fois depuis l’application mobile officielle puis de charger le profil sur PC.
- **Stockage des préréglages EQ** : l’**égaliseur 5 bandes actif** est enregistré dans le casque lui-même et se recharge automatiquement sur PC. En revanche, la **liste des préréglages personnalisés nommés** est stockée localement dans l’application de chaque appareil (téléphone / PC) et ne se synchronise pas automatiquement : pensez à les recréer dans l’application PC si nécessaire.
- **Limite de connexion BLE unique** : le Bathys n’accepte qu’une seule connexion BLE (GATT) active à la fois. Si l’application mobile officielle Focal & Naim est connectée en même temps, la connexion depuis le PC peut échouer : fermez l’application mobile ou désactivez temporairement le Bluetooth du téléphone pendant l’utilisation sur PC.
- **Mises à jour du firmware (DFU) bloquées** : par sécurité, les commandes d’écriture firmware (`0x0640`–`0x064F`) sont volontairement bloquées dans le relais. Effectuez toujours les mises à jour du firmware depuis l’application mobile officielle.
- **Licence et marques** : les scripts et le code de ce projet sont distribués sous licence [MIT](LICENSE). Les composants open source tiers téléchargés lors de l’installation (`scrcpy`, `Bumble`, `Bleak`) restent soumis à leurs licences respectives. Les marques, applications officielles et icônes **Focal**, **Naim**, **Bathys** et **Mimi** appartiennent à leurs propriétaires respectifs.
