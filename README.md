## LexBoosT OS™ 27.01
🌍 **Languages**: [🇫🇷 Français](#-documentation-française) | [🇬🇧 English](#-english-documentation)

-----
## 🇫🇷 Documentation française
### *Un Windows 11 léger, réactif et privé — sans sacrifier la stabilité*
**LexBoosT OS™** est un playbook [AME Wizard](https://ameliorated.io/) qui reconfigure Windows 11 en profondeur : services, tâches planifiées, applications intégrées, registre, réseau, GPU et confidentialité. Chaque réglage s'applique au compte courant **et** aux comptes créés plus tard, et un service de garde (**Guardian**) remet les réglages en place si une mise à jour Windows les écrase. Windows Update reste pleinement fonctionnel.

-----
### 📊 Ce que le playbook change
|Domaine|Volume|
| :- | :-: |
|Services Windows reconfigurés|**222**|
|Motifs d'applications AppX supprimées|**109**|
|Tâches planifiées désactivées ou supprimées|**~210**|
|Valeurs système et tâches surveillées par Guardian|**760 + 135**|
|Phases de déploiement|**7** (setup → packages → services → registre → confidentialité → finalisation → utilitaires)|

-----
### 🚀 Gains potentiels
Les gains dépendent fortement du matériel, des pilotes et de ce qui tournait avant l'installation. Ordres de grandeur attendus par rapport à un Windows 11 standard sur un PC de bureau récent :

|Indicateur|Gain attendu|D'où il vient|
| :- | :-: | :- |
|**Processus au repos**|**-30 à -50 %**|Services passés en manuel ou désactivés, applications intégrées et widgets supprimés|
|**RAM utilisée au repos**|**-0,5 à -1,5 Go**|Moins de processus de fond, compression mémoire désactivée à partir de 16 Go|
|**Activité disque et CPU en arrière-plan**|**Fortement réduite**|~210 tâches planifiées de télémétrie, diagnostic et maintenance désactivées|
|**Régularité des images (1 % low, micro-saccades)**|**Gain le plus notable en jeu**|Moins d'interruptions de fond, MMCSS jeux, modération d'interruptions réseau désactivée, HAGS|
|**FPS moyen**|**0 à +5 %**|Surtout dans les jeux limités par le CPU ; davantage avec l'option « Memory Integrity » désactivée|
|**Latence d'entrée et DPC**|**Réduite sur PC de bureau**|Tick dynamique désactivé (Intel), MMCSS actif en permanence, réglages de carte réseau|
|**Démarrage et ouverture de session**|**Plus rapides**|Moins de services et de tâches au démarrage, prefetch conservé|
|**Télémétrie sortante**|**Fortement réduite**|Collecte, diagnostics, publicité et IA désactivés. Pas zéro : Windows Update, le Store et l'activation restent fonctionnels|

> Les mitigations Spectre/Meltdown, SEHOP et CFG restent **actives** : leur coût est de 0 à 2 % sur les CPU récents, ce qui ne justifie pas l'exposition. Les seuls réglages qui échangent de la sécurité ou de la chaleur contre des performances sont des **options désactivées par défaut** (voir plus bas).

-----
### ✅ Ce que fait LexBoosT OS™
#### 💻 Système
- **Planificateur** : `Win32PrioritySeparation` = 0x26 (quanta courts et variables, priorité au premier plan), priorités IFEO abaissées pour l'indexation, Windows Update en arrière-plan et Phone Link
- **Mémoire** : noyau maintenu en RAM (`DisablePagingExecutive`), compression mémoire désactivée à partir de 16 Go, fusion de pages désactivée, prefetch conservé pour les démarrages d'applications
- **Démarrage (BCD)** : tick dynamique désactivé sur les PC de bureau Intel (conservé sur portable pour l'autonomie), menu de démarrage classique, protections AMD respectées
- **CPU** : TSX réactivé uniquement sur les processeurs Intel non vulnérables à TAA (CVE-2019-11135)
- **NTFS** : horodatage du dernier accès et noms courts 8.3 désactivés, zone MFT agrandie, TRIM conservé
- **Plan d'alimentation** basse latence et fichiers `.pow` importables par double-clic

#### 🌐 Réseau
- **TCP/IP** : RSS activé, auto-tuning normal, PRR, URO et USO activés, horodatages TCP et RSC désactivés, plage de ports dynamiques élargie
- **Carte réseau** : modération d'interruptions, déchargements LSO, économies d'énergie (EEE, Green Ethernet, mise en veille) désactivés sur l'adaptateur principal
- **Liaisons inutiles** retirées (LLDP, LLTD, NetBIOS sur TCP/IP) ; partage de fichiers et d'imprimantes conservé (NAS, imprimantes réseau)
- Choix volontaires : ECN et TCP Fast Open laissés aux valeurs Windows, aucune politique QoS/DSCP (elles cassaient Discord et sont ignorées par les box)

#### 🎮 Jeu et GPU
- **MMCSS « Games »** : priorité GPU 8, priorité 6, catégorie High, sensible à la latence
- **HAGS** (planification GPU accélérée par le matériel) activé dès qu'un GPU dédié NVIDIA, AMD ou Intel Arc est détecté
- **Game DVR / capture** désactivés ; optimisations des jeux fenêtrés (flip model) activées
- **DWM** : flip indépendant autorisé, animations XAML globales désactivées, télémétrie du compositeur coupée
- **Audio** : tâches MMCSS audio aux valeurs Windows (pas de craquements sous charge), protection automatique sur les CPU anciens ou à peu de cœurs

#### 🔒 Confidentialité
- **Télémétrie** au minimum autorisé par l'édition (stratégies + clés système), canaux de journaux de diagnostic désactivés
- **IA** : Copilot, Recall, Click to Do et les fonctions IA de Notepad désactivés par stratégie ; accès des applications aux modèles d'IA refusé
- **Publicité** : identifiant publicitaire, suggestions, contenus sponsorisés, Spotlight et recherche web dans le menu Démarrer désactivés
- **Télémétrie des outils** : .NET CLI et PowerShell désactivées
- **OneDrive** désinstallé et sa migration automatique des dossiers (KFM) bloquée

#### 🧹 Allègement
- **109 motifs d'applications AppX** supprimés (Bing, Clipchamp, Teams, Solitaire, Office Hub, widgets, Copilot, etc.) depuis une liste unique (`APPX-REMOVE-LIST.TXT`)
- **Microsoft Edge** supprimable en option
- **~210 tâches planifiées** de télémétrie et de diagnostic désactivées ; tâches absentes de Windows 11 26H2 retirées de la liste
- Fonctionnalités Windows superflues désactivées, nettoyage disque intégré

#### 👥 Multi-utilisateur et mises à jour
- **Tous les profils** : les réglages par utilisateur sont écrits dans chaque profil existant **et** dans le profil par défaut, donc les comptes créés plus tard en héritent
- **Guardian** : tâche système qui compare l'état de Windows à celui laissé par l'installation. Après une mise à jour qui change le build, elle restaure uniquement les valeurs et tâches gérées par le playbook. Journaux dans `C:\Windows\LexBoosTOS\Guardian\Logs`
- **Aucun verrouillage de version** : Windows Update, les mises à jour cumulatives et les mises à jour de fonctionnalités continuent de s'installer

#### 🛡️ Fiabilité
- **Point de restauration** et instantané des réglages créés automatiquement avant toute modification

#### ⚙️ Options à l'installation
|Option|Par défaut|Effet|
| :- | :-: | :- |
|Supprimer Microsoft Edge|Non|Désinstalle Edge et ses tâches de mise à jour|
|Installer un navigateur|Non|Brave, Firefox, Vivaldi, Chrome, Opera GX ou Zen|
|Garder Phone Link|Non|Conserve la liaison avec le téléphone (Cross Device)|
|Désactiver Memory Integrity (HVCI)|Non|Quelques % de FPS en plus, **moins de protection du noyau**|
|Désactiver les états de veille du CPU|Non|Latence minimale, **plus de chaleur et de consommation**, PC de bureau uniquement|
|Compresser les fichiers de Windows (CompactOS)|Non|Libère de l'espace disque, **aucun gain de FPS**, installation plus longue, installation neuve uniquement|

#### 🧰 Outils post-installation
Installateur de logiciels (INSTALLSOFTS), gestionnaires du menu Démarrer, des widgets, de l'UAC, du fichier d'échange, de Superfetch et des clichés VSS, compacteur de disque, nettoyeurs de navigateurs et de périphériques fantômes, débloat Discord, éditeur de flèches de raccourcis, sélecteur de couleur de dossiers, curseurs, explorateur des paramètres d'alimentation, outils GPU, TimerResolution, ViVeTool, Nilesoft Shell, Autoruns et DevManView.

-----
### 📥 Installation
1. **Prérequis**
   1. Windows 11 **25H2 (26200)**, **26H2 (26300)** ou **build 28000**
   1. Pilotes à jour (chipset, GPU, réseau)
   1. Aucune mise à jour Windows en attente, connexion Internet active, PC portable sur secteur
   1. Antivirus tiers désinstallé et protection en temps réel de Defender désactivée le temps de l'installation (exigence d'AME Wizard)
   1. **OneDrive est supprimé, dossier `%UserProfile%\OneDrive` compris** : synchronisez ou copiez vos fichiers avant
1. **Ouvrez** le playbook dans AME Wizard
1. **Choisissez** les options (navigateur, Edge, Phone Link, HVCI, états de veille du CPU)
1. **Redémarrez** une fois l'installation terminée

**Matériel conseillé** : CPU Intel Core 8e génération / AMD Ryzen ou plus récent, 16 Go de RAM, SSD NVMe. 8 Go fonctionnent, mais la compression mémoire est alors conservée.

-----
## 🇬🇧 English Documentation
### *A lean, responsive, private Windows 11 — without trading away stability*
**LexBoosT OS™** is an [AME Wizard](https://ameliorated.io/) playbook that deeply reconfigures Windows 11: services, scheduled tasks, built-in apps, registry, network, GPU and privacy. Every setting applies to the current account **and** to accounts created later, and a watchdog (**Guardian**) puts the settings back if a Windows update overwrites them. Windows Update keeps working normally.

-----
### 📊 What the playbook changes
|Area|Volume|
| :- | :-: |
|Windows services reconfigured|**222**|
|AppX app patterns removed|**109**|
|Scheduled tasks disabled or deleted|**~210**|
|System values and tasks watched by Guardian|**760 + 135**|
|Deployment phases|**7** (setup → packages → services → registry → privacy → finalize → utilities)|

-----
### 🚀 Potential gains
Gains depend heavily on hardware, drivers and what was running before installation. Expected orders of magnitude compared with stock Windows 11 on a recent desktop PC:

|Metric|Expected gain|Where it comes from|
| :- | :-: | :- |
|**Idle processes**|**-30 to -50%**|Services set to manual or disabled, built-in apps and widgets removed|
|**Idle RAM usage**|**-0.5 to -1.5 GB**|Fewer background processes, memory compression disabled from 16 GB|
|**Background disk and CPU activity**|**Greatly reduced**|~210 telemetry, diagnostic and maintenance tasks disabled|
|**Frame pacing (1% lows, micro-stutter)**|**Most noticeable gaming gain**|Fewer background interruptions, MMCSS Games task, NIC interrupt moderation off, HAGS|
|**Average FPS**|**0 to +5%**|Mostly in CPU-bound games; more with the "Memory Integrity off" option|
|**Input and DPC latency**|**Lower on desktops**|Dynamic tick disabled (Intel), MMCSS always active, NIC settings|
|**Boot and sign-in**|**Faster**|Fewer startup services and tasks, prefetch kept|
|**Outgoing telemetry**|**Greatly reduced**|Data collection, diagnostics, ads and AI disabled. Not zero: Windows Update, the Store and activation keep working|

> Spectre/Meltdown mitigations, SEHOP and CFG stay **enabled**: they cost 0-2% on recent CPUs, which is not worth the exposure. The only settings that trade security or heat for performance are **opt-in options, off by default** (see below).

-----
### ✅ What LexBoosT OS™ Does
#### 💻 System
- **Scheduler**: `Win32PrioritySeparation` = 0x26 (short, variable quanta, foreground boost), lower IFEO priorities for indexing, background Windows Update and Phone Link
- **Memory**: kernel kept in RAM (`DisablePagingExecutive`), memory compression disabled from 16 GB, page combining disabled, prefetch kept for app launches
- **Boot (BCD)**: dynamic tick disabled on Intel desktops (kept on laptops for battery life), classic boot menu, AMD safeguards respected
- **CPU**: TSX re-enabled only on Intel CPUs not vulnerable to TAA (CVE-2019-11135)
- **NTFS**: last-access timestamps and 8.3 short names disabled, larger MFT zone, TRIM kept
- **Low-latency power plan**, and `.pow` files importable by double-click

#### 🌐 Network
- **TCP/IP**: RSS on, normal auto-tuning, PRR, URO and USO on, TCP timestamps and RSC off, wider dynamic port range
- **NIC**: interrupt moderation, LSO offloads and power saving (EEE, Green Ethernet, sleep) disabled on the primary adapter
- **Unused bindings** removed (LLDP, LLTD, NetBIOS over TCP/IP); file and printer sharing kept (NAS, network printers)
- Deliberate choices: ECN and TCP Fast Open left at Windows defaults, no QoS/DSCP policies (they broke Discord and home routers ignore them)

#### 🎮 Gaming & GPU
- **MMCSS "Games"**: GPU priority 8, priority 6, High category, latency sensitive
- **HAGS** (hardware-accelerated GPU scheduling) enabled when a dedicated NVIDIA, AMD or Intel Arc GPU is detected
- **Game DVR / capture** disabled; optimizations for windowed games (flip model) enabled
- **DWM**: independent flip allowed, global XAML animations disabled, compositor telemetry off
- **Audio**: MMCSS audio tasks at Windows values (no crackling under load), automatic guard on old or low-core CPUs

#### 🔒 Privacy
- **Telemetry** at the lowest level the edition allows (policies + system keys), diagnostic log channels disabled
- **AI**: Copilot, Recall, Click to Do and Notepad AI features disabled by policy; app access to AI models denied
- **Ads**: advertising ID, suggestions, sponsored content, Spotlight and web search in Start disabled
- **Tool telemetry**: .NET CLI and PowerShell telemetry disabled
- **OneDrive** uninstalled and its automatic folder backup (KFM) blocked

#### 🧹 Debloat
- **109 AppX app patterns** removed (Bing, Clipchamp, Teams, Solitaire, Office Hub, widgets, Copilot, and more) from a single list (`APPX-REMOVE-LIST.TXT`)
- **Microsoft Edge** removable as an option
- **~210 scheduled tasks** for telemetry and diagnostics disabled; tasks that no longer exist on Windows 11 26H2 removed from the list
- Unneeded Windows features disabled, built-in disk cleanup

#### 👥 Multi-user & updates
- **All profiles**: per-user settings are written to every existing profile **and** to the default profile, so accounts created later inherit them
- **Guardian**: a system task that compares Windows with the state left by the installation. After an update that changes the build, it restores only the values and tasks managed by the playbook. Logs in `C:\Windows\LexBoosTOS\Guardian\Logs`
- **No version lock**: Windows Update, cumulative updates and feature updates keep installing

#### 🛡️ Reliability
- **Restore point** and settings snapshot created automatically before any change

#### ⚙️ Install options
|Option|Default|Effect|
| :- | :-: | :- |
|Remove Microsoft Edge|No|Uninstalls Edge and its update tasks|
|Install a browser|No|Brave, Firefox, Vivaldi, Chrome, Opera GX or Zen|
|Keep Phone Link|No|Keeps the phone connection (Cross Device)|
|Disable Memory Integrity (HVCI)|No|A few % more FPS, **less kernel protection**|
|Disable CPU idle states|No|Lowest latency, **more heat and power draw**, desktops only|
|Compress Windows files (CompactOS)|No|Frees disk space, **no FPS gain**, longer installation, fresh install only|

#### 🧰 Post-install tools
Software installer (INSTALLSOFTS), managers for Start menu, widgets, UAC, page file, Superfetch and VSS snapshots, drive compactor, browser and ghost-device cleaners, Discord debloater, shortcut arrow editor, folder color picker, cursors, power settings explorer, GPU tools, TimerResolution, ViVeTool, Nilesoft Shell, Autoruns and DevManView.

-----
### 📥 Installation
1. **Requirements**
   1. Windows 11 **25H2 (26200)**, **26H2 (26300)** or **build 28000**
   1. Up-to-date drivers (chipset, GPU, network)
   1. No pending Windows updates, active Internet connection, laptops plugged in
   1. Third-party antivirus uninstalled and Defender real-time protection turned off during installation (AME Wizard requirement)
   1. **OneDrive is removed, including the `%UserProfile%\OneDrive` folder**: sync or copy your files first
1. **Open** the playbook in AME Wizard
1. **Pick** your options (browser, Edge, Phone Link, HVCI, CPU idle states)
1. **Reboot** once installation is complete

**Recommended hardware**: Intel Core 8th gen / AMD Ryzen or newer, 16 GB RAM, NVMe SSD. 8 GB works, but memory compression is then kept.

-----
### 💙 Support the Project
- 🌐 Website: [astralex](https://lextermina7.wixsite.com/astralex)
- ☕ Donate: [Ko-fi](https://ko-fi.com/lexboostdev)
-----
*LexBoosT OS™ — Built for performance. Engineered for reliability.*
