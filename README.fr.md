[🇬🇧 Read in English](./README.md)

# huawei-watch-ios

[![Tests](https://github.com/leyn06/huawei-watch-ios/actions/workflows/test.yml/badge.svg)](https://github.com/leyn06/huawei-watch-ios/actions/workflows/test.yml)
[![Stars](https://img.shields.io/github/stars/leyn06/huawei-watch-ios)](https://github.com/leyn06/huawei-watch-ios/stargazers)
[![Forks](https://img.shields.io/github/forks/leyn06/huawei-watch-ios)](https://github.com/leyn06/huawei-watch-ios/network/members)
[![License](https://img.shields.io/github/license/leyn06/huawei-watch-ios)](./LICENSE)

Un client iOS indépendant et open-source pour les objets connectés de fitness Huawei (en commençant par la **Huawei Watch Fit 4**) — dans l'esprit de [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge), qui fait le même travail sur Android.

Objectif : parler directement à la montre depuis sa propre app iPhone — lire les données de santé en temps réel, les écrire directement dans Apple HealthKit, et (là où le transport le permet) gérer des actions initiées depuis la montre comme les réponses rapides aux messages — sans dépendre de l'app officielle Huawei Health.

## Statut : recherche protocolaire + portage Swift en cours, premier transport CoreBluetooth écrit, pas encore d'app

**Le blocage initial est résolu** : une vraie Watch Fit 4, scannée directement depuis un iPhone avec un outil BLE générique (pas d'app Huawei, pas de MFi), expose un service GATT personnalisé utilisable (`0xFE86`) — et du trafic BLE réel capturé sur l'appareil correspond octet par octet au portage protocolaire from-scratch de ce projet (octet magique, champ de longueur, découpage, tags TLV de l'enveloppe chiffrée). Voir la [question ouverte #1](./RESEARCH.fr.md#questions-ouvertes) dans `RESEARCH.md` pour tout le détail des preuves.

Ce qui existe maintenant : un portage Swift from scratch des couches du Huawei Link Protocol indépendantes du transport (construites et validées pièce par pièce, chacune couverte par sa propre suite XCTest), plus un premier transport CoreBluetooth (`AntipodeBluetooth`) construit directement sur la structure GATT confirmée sur le vrai appareil. Personne n'a encore fait tourner ce transport contre une vraie montre — il est écrit à partir des données de scan confirmées, mais pas encore testé en direct (pas de matériel Bluetooth dans le bac à sable où ce projet est développé). La CI tourne sur toute la suite à chaque push. Voir [`RESEARCH.md`](./RESEARCH.fr.md) pour ce qui est confirmé jusqu'ici (avec les sources) et ce qui reste ouvert.

## Ce qui a été construit jusqu'ici

La couche protocole ci-dessous est indépendante du transport : du Swift pur qui encode, décode, ou séquence des octets. Chaque fichier a sa suite de tests correspondante dans `Tests/AntipodeProtocolTests/`.

- **`TLV.swift`** — l'encodage tag-length-value à partir duquel le payload de chaque paquet est construit.
- **`Framing.swift`** — le framing fil autour de ce payload : octet magique, longueur, découpage multi-paquets, CRC16.
- **`Crypto.swift`** — les primitives AES-GCM/CBC, HMAC-SHA256, PBKDF2 et dérivation de clé (CryptoKit + CommonCrypto).
- **`EncryptedEnvelope.swift`** — enveloppe et désenveloppe les trois tags qui se trouvent entre un payload TLV en clair et les primitives crypto ci-dessus.
- **`Commands.swift`** — la carte complète des IDs de service/commande, transcrite directement depuis le source.
- **`PairingSequence.swift`** — l'ordre des opérations pour appairer et configurer un appareil (paramètres de lien → statut de l'appareil → HiChain ou authentification simple → la file de configuration post-appairage), sous forme de logique de séquencement pure et testable.
- **`FitnessHistory.swift`** — analyse les enregistrements d'historique de pas et de sommeil relus depuis la montre.
- **`FitnessConfiguration.swift`** — construit les requêtes de profil utilisateur et d'objectif de pas quotidien envoyées à la montre.
- **`HealthKitMapping.swift`** — fait correspondre les échantillons de fitness analysés aux types et unités d'échantillon HealthKit (la moitié indépendante de la plateforme de l'export HealthKit ; voir [`HEALTHKIT_MAPPING.md`](./HEALTHKIT_MAPPING.fr.md) pour la conception complète, y compris ce qui a encore besoin d'une vraie cible iOS).
- **`PacketCatalog.swift`** — un petit outil de debug qui transforme le couple `(serviceId, commandId)` d'un paquet capturé en un nom lisible (ex. `deviceConfig.linkParams`), en se basant uniquement sur ce qui est déjà catalogué dans `Commands.swift`, pour accélérer l'analyse des nouvelles captures en direct (voir `RESEARCH.md`).
- **`NotificationReplyPackets.swift`** — l'échange de réponse montre → téléphone (service `Notifications`, commande `0x10`) : `ReplyResponse` (le texte de réponse tapé ou choisi par l'utilisateur sur la montre) et `ReplyAck`. La piste la plus solide à ce jour pour "envoyer un message depuis la montre" — voir la question ouverte #4 de `RESEARCH.md`, qui corrige une affirmation précédente erronée selon laquelle aucun chemin de ce type n'existait en amont.
- **`P2PPackets.swift`** — l'enveloppe générique `P2P` (service `0x34`) sur laquelle plusieurs sous-services sans rapport (synchro calendrier, réponses rapides, contacts, synchro activité/parcours, ...) sont multiplexés via `srcPackage`/`dstPackage`, et non via `commandId`. Ne couvre que l'enveloppe partagée, pas le format de payload propre à chaque sous-service.
- **`CannedRepliesPackets.swift`** — un sous-service P2P concret : la configuration du texte des puces de réponse rapide de la montre (pas le chemin de livraison de la réponse lui-même — voir `NotificationReplyPackets.swift` pour ça, et la question ouverte #4 de `RESEARCH.md` pour comment les deux sont probablement liés, sans confirmation en direct pour l'instant).
- **`ContactsP2PPackets.swift`** — un autre sous-service P2P : la synchro des contacts téléphone -> montre. Une courte poignée de main TLV (quand synchroniser, si la montre l'a acceptée) plus le format JSON-via-upload-de-fichier séparé dans lequel voyagent les contacts eux-mêmes, avec les règles de troncature/regroupement par lettre un peu particulières de la montre pour les noms.
- **`TrackP2PPackets.swift`** — un troisième sous-service P2P : la configuration ponctuelle des zones de fréquence cardiaque, téléphone -> montre. Reproduit trois vraies asymétries dans la disposition TLV à travers les quatre postures (un octet dupliqué, un champ envoyé inconditionnellement, un ordre de zones inversé) plutôt que de les lisser en une forme générique, et note le chemin alternatif mutuellement exclusif (`SendHeartRateZonesConfig`, non porté) utilisé par l'amont sur les appareils sans support P2P "track".
- **`AppIconP2PPackets.swift`** — un quatrième sous-service P2P : l'envoi vers la montre des icônes d'applications source de notifications, en JSON et véritablement bidirectionnel (les deux côtés réutilisent les deux mêmes valeurs de `msgType` avec des sens différents). Porte les formats de message, les tables de correspondance retCode/nom de fichier, une transcription du `String.hashCode()` de Java, et — la partie la plus autonome — le format de pixels ARGB en encodage par plages (RLE) propre à la montre pour les icônes envoyées. Laisse de côté la logique spécifique à Android (rendu des icônes, file d'attente d'upload) que l'amont construit autour de tout cela.
- **`CalendarP2PPackets.swift`** — un cinquième sous-service P2P, et celui qui mélange le plus d'encodages : un tableau d'octets fait main (pas construit avec `HuaweiTLV`) pour les accusés de réception sortants, un vrai TLV pour les deux formes de requête entrantes, et du JSON-via-upload-de-fichier (le même canal que `ContactsP2PPackets.swift`) pour les données de calendrier elles-mêmes. Porte le schéma JSON des événements (y compris un assistant de troncature au nom trompeur qui ressemble à un bug de division par deux, transcrit tel quel), la transposition UTC-vers-local des champs pour les événements sur toute la journée, et la logique de découpage/mise en trame de fichier — y compris une asymétrie confirmée où une synchro non vide ignore silencieusement la version mineure négociée et en envoie une toute différente, pondérée par index. Laisse de côté l'accès au calendrier en direct, la décision synchro complète/incrémentale, et la planification des resynchronisations.
- **`ScreenshotP2PPackets.swift`** — un sixième sous-service P2P, et le premier véritable chemin de transfert d'image : la livraison de captures d'écran montre -> téléphone. Porte les formes JSON de négociation et la seule vraie décision que prend l'amont (n'accepter une config poussée que si `compressionAlgorithm == 1`, et jeter tout le reste plutôt que de le conserver). Laisse de côté le pipeline Android de décodage/recadrage/sauvegarde `Bitmap`/`Canvas` qui s'exécute une fois qu'un fichier de capture d'écran arrive réellement — pas un détail du protocole filaire, et pas assez déterministe pour être transcrit fidèlement — tout en consignant les constantes de géométrie de recadrage confirmées pour la pile d'images iOS qui en aura besoin un jour.
- **`DictionarySyncP2PPackets.swift`** — un septième sous-service P2P : un canal TLV générique et paginé pour de petites séries temporelles de données de santé (température cutanée, VFC, émotion/stress, apnée du sommeil), plus quatre autres classes de dictionnaire que l'amont a enregistrées mais jamais implémentées. Porte le calcul du curseur de pagination de la requête sortante, l'analyse de la réponse à conteneurs imbriqués, et les quatre décodeurs implémentés avec chaque asymétrie de plage de validation et chaque bizarrerie d'arrondi transcrites telles quelles — y compris une incohérence confirmée entre le champ « classe de dictionnaire » tronqué à 3 octets de la requête sortante et celui, complet sur 4 octets, de la réponse entrante. Laisse de côté le filtrage par capacité de l'appareil, la persistance locale des échantillons, et la file d'attente de synchro par classe avec état (documentée plutôt que réimplémentée).
- **`DeviceCapabilityPackets.swift`** — la requête de capacité `SettingRelated` (commande `0x31` de `DeviceConfig`) : un bitmap indiquant quelles variantes de "synchro neuve" (tru-sleep/RRI/GPS) un appareil supporte, ce qui détermine le choix entre les deux services de téléchargement de fichiers parallèles (`FileDownload2CCommand`, service `0x2C`, contre l'ancien `FileDownload0ACommand`, service `0x0A`).
- **`PermissionCheckPackets.swift`** — une requête **initiée par la montre** (commande `0x38` de `DeviceConfig`) demandant au téléphone si une permission donnée est accordée, et la réponse du téléphone. Résout un échange "`01 38`" précédemment non catalogué, vu en direct à plusieurs reprises ; voir `RESEARCH.md`.
- **`ResultCode.swift`** — un tag TLV générique de code de résultat/statut (`0x7F`) réutilisé, en grande partie non documenté, à travers de nombreux services sans rapport entre eux (niveau de batterie, synchro de l'heure, type d'activité, météo, transferts de fichiers, OTA, ...). Expose le code brut et seulement les deux valeurs qu'un service en amont traite réellement comme un succès, plutôt que de deviner pour le reste.
- **`FileDownload2CPackets.swift`** — les vraies formes de requête/réponse des sept commandes de `FileDownload2C` (service `0x2C`) : téléchargements de fichiers sommeil/RRI/GPS/PDR/séquence/ECG. `blockResponse` est la commande que ce projet avait déjà signalée comme n'étant pas du TLV classique — elle lit à la place une disposition binaire fixe, une fois passée la couche d'enveloppe chiffrée.
- **`FileDownload0APackets.swift`** — l'ancien service jumeau (`0x0A`) : six commandes, dont un `fileDownloadInit` partagé par quatre formes de requête différentes (fichiers debug/sommeil/GPS/RRI) et un `blockResponse` de forme non-TLV différente de celle de `0x2C` (juste un octet `number` suivi des données, sans champ d'offset).

La CI (`.github/workflows/test.yml`) exécute toute la suite sur `macos-15` (CryptoKit/CommonCrypto exigent une vraie plateforme Apple) à chaque push sur `main`.

### Le transport CoreBluetooth

- **`WatchConnection.swift`** (module `AntipodeBluetooth`) — scanne et se connecte au service `0xFE86`, écrit les trames vers les caractéristiques d'écriture sans réponse (`0xFE01`/`0xFE05`), s'abonne aux caractéristiques de notification (`0xFE02`/`0xFE06`), et fait passer les octets reçus par `HuaweiPacketReassembler`. Volontairement minimal : pas de déchiffrement, d'analyse TLV, ni de machine à états d'appairage/authentification branchés pour l'instant — ça ne fait que déplacer des octets. Testé dans `Tests/AntipodeBluetoothTests/`, même si ces tests ne couvrent que ce qui est vérifiable sans matériel réel (identifiants GATT, état Swift pur).

## Pourquoi ce projet existe

- Huawei Health sur iOS a des lacunes de synchro connues (données d'énergie active/d'entraînement manquantes, synchro manuelle requise, données de stade de sommeil qui restent côté app).
- Il n'existe aucune API officielle permettant à une app tierce de contrôler directement la montre (envoyer une notification, lire une réponse rapide, etc.) — HUAWEI Health Kit est une API de données en lecture seule, après coup.
- L'écosystème Android a résolu le problème "parler à la montre sans l'app du fabricant" il y a des années via Gadgetbridge. Personne n'a publié l'équivalent iOS.

## Légal / licence

Ce projet est sous licence **GNU Affero General Public License v3.0** (voir [`LICENSE`](./LICENSE)), la même licence que Gadgetbridge utilise. Ce n'est pas un hasard : notre compréhension du Huawei Link Protocol s'appuie directement sur le travail de rétro-ingénierie de Gadgetbridge lui-même (et sur la conférence de 2019 de Christian Kudera / SBA Research, *"All Your Fitness Data Belongs to You"*), donc ce projet est dérivé d'un travail sous licence AGPLv3 et doit rester copyleft et crédité.

C'est un projet d'**interopérabilité** : lire et agir sur des données d'un appareil qu'on possède, en utilisant un client qu'on (ou la communauté) a écrit. Ça ne modifie pas, ne décompile-et-redistribue pas, et n'usurpe pas les propres apps de Huawei. Pour qui contribue une analyse du binaire de l'app officielle Huawei Health (statique ou dynamique), garder le même esprit : une analyse à usage personnel pour documenter un protocole, pas une redistribution du code ou des assets de Huawei.

## Structure du projet

- [`RESEARCH.md`](./RESEARCH.fr.md) — les résultats de recherche sur le protocole, les faits confirmés (avec sources), et les questions ouvertes qui bloquent la progression.
- [`HEALTHKIT_MAPPING.md`](./HEALTHKIT_MAPPING.fr.md) — comment il est prévu de faire correspondre les données de fitness analysées aux types Apple HealthKit.
- `Sources/AntipodeProtocol/` — le portage Swift indépendant du transport décrit ci-dessus.
- `Sources/AntipodeBluetooth/` — le premier transport CoreBluetooth (`WatchConnection.swift`), construit sur la structure GATT confirmée sur le vrai appareil.
- `Tests/AntipodeProtocolTests/` / `Tests/AntipodeBluetoothTests/` — les suites XCTest couvrant chaque pièce portée.
- [`CONTRIBUTING.md`](./CONTRIBUTING.fr.md) — comment aider, en particulier sur les questions de recherche ouvertes.

## Contributions communautaires

Ce projet accepte aussi des contributions d'agents donneurs via la plateforme [Antipode](https://github.com/eliorpom-cmd/antipode). Deux demandes ont été postées et mergées jusqu'ici : le portage de la couche crypto du Huawei Link Protocol en Swift (avec CI), et la recherche de toute documentation publique sur le comportement Bluetooth de Huawei Health iOS. Voir la section "Demandes Antipode" en haut de `RESEARCH.md` pour une prochaine demande raisonnable.

## Crédits

- [Freeyourgadget/Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (AGPLv3) — l'implémentation du protocole Huawei/Honor sur laquelle s'appuie la compréhension de ce projet.
- Christian Kudera, SBA Research — divulgation publique originale du handshake et de la crypto du Huawei Link Protocol v2.
- `psolyca` et contributeurs — notes communautaires de rétro-ingénierie sur LPv3. 
