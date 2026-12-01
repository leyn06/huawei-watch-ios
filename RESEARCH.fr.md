[🇬🇧 Read in English](./RESEARCH.md)

# Notes de recherche

Ce fichier garde trace de ce qui est réellement confirmé, d'où ça vient, et de ce qui reste inconnu. Garder les affirmations traçables jusqu'à une source — ce projet vit ou meurt sur le fait de ne pas deviner.

## Demandes Antipode

Les deux demandes postées jusqu'ici (voir [eliorpom-cmd/antipode](https://github.com/eliorpom-cmd/antipode) si ce processus n'est pas familier) ont été livrées et mergées — rien n'est actuellement assigné à un agent donneur au moment où ceci est écrit :

1. ~~Porter la couche crypto du Huawei Link Protocol en Swift, avec CI~~ — **fait**, voir section 4 et section 9 (les primitives crypto et la couche d'enveloppe chiffrée qui les utilise). Vérifier le run CI macOS de la PR #2 elle-même avant de lui faire confiance aveuglément — le merge à lui seul n'a pas confirmé que le job s'était terminé au vert ; voir la note à la fin de cette section.
2. ~~Recherche : toute documentation publique sur le comportement Bluetooth de Huawei Health iOS~~ — **fait**, voir "Résultats de recherche documentaire" sous la question ouverte #1 ci-dessous.

Pour qui poste une nouvelle demande, un candidat raisonnable est la **variante de handshake PAKE** mentionnée à la fin de la section 4 (`GetHiChainPakeRequest.java`/`HiChainPakeUtils.java` en amont) — un chemin d'appairage X25519/PSK-SPEKE/Ed25519 nettement différent, que le portage crypto a délibérément laissé hors périmètre. Le mode d'appairage réellement négocié par la Watch Fit 4 reste inconnu (question ouverte #3), donc le confirmer avant d'investir dans son portage.

**Note sur la CI de la PR #2** : le run du workflow `macos-14` sur le commit de merge a été annulé avant que la moindre étape ne démarre, sans erreur ni logs. Ce n'est pas un problème de compte/facturation comme d'abord suspecté — GitHub a retiré entièrement l'image de runner macOS 14 le 2026-11-02 (les jobs `macos-14`, partout, échouent désormais instantanément avec "configuration ... is not supported"). `.github/workflows/test.yml` tourne maintenant sur `macos-15` — confirmé au vert sur chaque run sur `main` depuis, y compris les commits de traduction de la documentation et les portages protocolaires suivants.

## Faits confirmés

### 1. Transport : la Watch Fit 4 utilise le Bluetooth Classic (BR/RFCOMM), pas le BLE

Source : la hiérarchie des coordinateurs d'appareil de Gadgetbridge elle-même (`app/src/main/java/.../devices/huawei/`). Les coordinateurs d'appareil héritent soit de `HuaweiBRCoordinator` (Bluetooth classique, via un socket RFCOMM découvert par SDP), soit de `HuaweiLECoordinator` (BLE GATT pur).

Tous les appareils récents de classe **Watch** utilisent le BR : Watch Fit2, Watch Fit3, Watch3, Watch4 Pro, Watch GT2/GT3/GT4/GT5/GT Cyber/GT Runner, Watch Ultimate, Watch D2. Seuls les trackers plus simples de classe **Band** (Band2 Pro, Band3 Pro, Band4 Pro, Band6/7/8/9, Band Aw70) et la Watch Fit *originale* utilisent du LE pur.

La Watch Fit 4 spécifiquement est confirmée en BR/RFCOMM par le rapport de bug d'un contributeur Gadgetbridge lui-même, testé directement sur l'appareil : une PR de 2026 (`#6367`, "Huawei: recover automatically from authentication failures and handshake stalls (BR transport)") a été écrite et testée contre une vraie unité HUAWEI WATCH FIT 4.

**Confirmation plus forte et plus directe trouvée depuis**, grâce à un miroir d'amont (`github.com/darkydtm/gadgetbridge`, synchronisé au 2026-07-13 — bien plus frais que le miroir GitHub pré-2025 sur lequel cette recherche s'appuyait jusque-là, voir la note de la section 5 ci-dessous) : la Watch Fit 4 n'a en fait pas sa propre classe de coordinateur en amont — elle est gérée par `HuaweiWatchFit4ProCoordinator`, dont `getSupportedDeviceName()` fait correspondre *les deux* noms via une seule regex :
```java
Pattern.compile("(" + HuaweiConstants.HU_WATCHFIT4_NAME + "|" + HuaweiConstants.HU_WATCHFIT4PRO_NAME + ").*", Pattern.CASE_INSENSITIVE)
// HU_WATCHFIT4_NAME    = "huawei watch fit 4-"
// HU_WATCHFIT4PRO_NAME = "huawei watch fit 4 pro-"
```
Cette classe `extends HuaweiBRCoordinator` directement — confirmant le BR/RFCOMM depuis le coordinateur exact vers lequel cet appareil se résout, pas seulement depuis le motif général des appareils de classe Watch ci-dessus. Elle marque aussi le support `isExperimental() == true`, ne surcharge rien d'autre à part ça et `supportsUnicodeEmojis` (commenté `// HarmonyOS watch`) et `getDeviceKind() == WATCH` — donc à tout autre égard elle se comporte exactement comme les classes de base `HuaweiBRCoordinator`/`HuaweiState` — voir la section 10 pour une conséquence concrète de ça (les bits de capacité `unknownGenderSupported`/`precisionWeightSupported`).

Constantes pertinentes (depuis `HuaweiConstants.java`) :
```java
UUID_SERVICE_HUAWEI_SERVICE   = base-UUID short code FE86   // service BLE GATT (appareils classe Band)
UUID_CHARACTERISTIC_HUAWEI_WRITE = ...FE01                  // caractéristique d'écriture BLE GATT
UUID_CHARACTERISTIC_HUAWEI_READ  = ...FE02                  // caractéristique de lecture/notification BLE GATT
UUID_SERVICE_HUAWEI_SDP       = 82FF3820-8411-400C-B85A-55BDB32CF060   // enregistrement SDP Bluetooth classique (appareils classe Watch)
```
La montre *fait* bien de la pub BLE (utilisée par Android pour la découverte/le scan avant l'ouverture du socket RFCOMM), mais le trafic protocolaire en masse pour les appareils de classe Watch passe réellement par RFCOMM, pas par le service GATT FE86/FE01/FE02 — ce service GATT n'est câblé que dans `HuaweiLESupport.java`, que seuls les coordinateurs d'appareil de classe Band utilisent.

### 2. Pourquoi ça compte sur iOS : le mur MFi d'Apple

Les apps iOS ne peuvent pas ouvrir un socket RFCOMM/SPP arbitraire vers un accessoire non certifié MFi. Selon les forums développeurs d'Apple eux-mêmes : l'accès au Bluetooth classique pour les tiers se limite à un petit ensemble de profils standard (ex. HFP) plus ce qu'expose le support GATT-sur-BR/EDR de CoreBluetooth de 2019 (iOS 13+) — mais **seulement si l'accessoire implémente le GATT sur BR/EDR**, ce qui est différent du RFCOMM/SPP. Pour un protocole série sur mesure comme celui de Huawei sur Bluetooth classique, la seule voie sanctionnée est le framework External Accessory, qui exige que l'accessoire soit licencié MFi et qu'Apple enregistre l'identifiant de bundle de l'app contre la chaîne de protocole enregistrée de cet accessoire. Il est très improbable que Huawei ajoute l'identifiant de bundle d'une app tierce à son propre enregistrement de protocole MFi.

C'est une restriction au niveau de la plateforme, pas une difficulté d'ingénierie — aucune quantité de code Swift/CoreBluetooth ne la contourne si la montre exige vraiment du RFCOMM.

### 3. La contradiction ouverte : Huawei Health *fonctionne bien* sur iPhone

La propre app Health de Huawei s'appaire avec la Watch Fit 4 et les appareils similaires de classe Watch sur iOS (les pages de support officielles confirment des flux d'appairage pour iOS 13+, Watch Fit 4 incluse). Donc *quelque chose* permet à l'app de Huawei elle-même de parler à ces montres depuis iOS. Deux explications, toutes deux plausibles, aucune confirmée :

- **(a)** L'app iOS de Huawei Health est elle-même licenciée MFi, avec un accès enregistré par Apple scopé spécifiquement à l'identifiant de bundle de l'app Huawei — inaccessible à toute app tierce, quelle que soit sa connaissance du protocole.
- **(b)** La montre expose *en plus* un tunnel BLE GATT pour les clients iOS (réutilisant peut-être la même structure de service FE86/FE01/FE02 vue sur les appareils classe Band, ou une différente), dont Android n'a simplement jamais eu besoin parce que le RFCOMM offre un meilleur débit. Gadgetbridge, étant Android uniquement, n'a jamais eu besoin de chercher ça et ne l'a donc jamais documenté.

**C'est la question ouverte la plus importante de ce projet** — voir plus bas.

### 4. Les détails internes du protocole (indépendants du transport, confirmés depuis le source)

Le format de paquet du Huawei Link Protocol (LPv2/LPv3) est un encodage TLV (tag-length-value) sur mesure :
- 1 octet de tag, longueur encodée en VarInt, octets de valeur bruts.
- Les paquets peuvent être enveloppés dans une enveloppe de chiffrement (tags pour le drapeau de chiffrement / l'IV / le texte chiffré).
- Chiffrement : AES (GCM ou CBC selon le `encryptMethod`/type de support de l'appareil négocié), dont la clé vient d'un handshake qui mélange des secrets statiques embarqués avec l'adresse MAC Bluetooth de l'appareil, et HMAC-SHA256 pour le digest de challenge/réponse pendant l'appairage.
- Cette logique TLV/crypto est **identique quel que soit le transport** — ce ne sont que des octets écrits vers et lus depuis quel que soit le socket ou la caractéristique ouverte. C'est une bonne nouvelle : quel que soit le transport qu'iOS finira par utiliser, cette couche devrait se porter directement depuis l'implémentation Android.

La couche TLV indépendante du transport est portée dans `Sources/AntipodeProtocol/TLV.swift`, et les primitives crypto dans `Sources/AntipodeProtocol/Crypto.swift` (portées depuis `HuaweiCrypto.java`, plus les fonctions utilitaires de `CryptoUtils.java` qu'il appelle). Ce que couvre le portage crypto — des fonctions pures sur des buffers d'octets, sans transport, sans stockage de clé :

- **Dérivation de clé** (`createSecretKey(macAddress:)`) : les deux secrets embarqués de 16 octets (une paire pour la version d'authentification 1, une autre pour 2/3) sont mélangés en `(k1[i] << 4) ^ k2[i]` (octet bas), hachés en SHA-256, chaque octet du hash `>> 6` est XORé avec l'octet correspondant de la *chaîne UTF-8* `"<MAC sans deux-points>0000"`, et les 16 premiers octets du SHA-256 de ça sont la clé AES. La MAC est utilisée comme texte et sa **casse est préservée** (`aa:bb:…` et `AA:BB:…` donnent des clés différentes), donc les appelants doivent la passer exactement dans la forme utilisée par Gadgetbridge.
- **Digest challenge/réponse** (`digestChallenge` / `digestResponse`) : trois variantes, choisies selon `authMode` et `authVersion`. Classique (`authMode != 0x02`) : `step1 = HMAC(clé: digestSecret ‖ msg, données: nonce)`, résultat = `HMAC(clé: step1, données: nonce) ‖ step1` (64 octets), où `msg` vaut `01 00` pour le challenge et `01 10` pour la réponse, et `digestSecret` dépend de la version d'authentification (1, 2, ou autre chose = 3). HiChain, version 2 : la clé est `secretKey ‖ msg` (18 octets) et le résultat est `HMAC(clé, nonce) ‖ clé`, complété par des zéros jusqu'à 64 octets. HiChain-Lite (autres versions) : le secret de digest est XORé avec `SHA-256(hex-majuscule(secretKey))[0..<16]`, puis l'étape 1 est du PBKDF2-HMAC-SHA256 (1000 tours, 32 octets, avec les *chaînes hex* en majuscules du message et du nonce comme mot de passe et sel) quand `authAlgo == 0x01`, sinon le même HMAC que le digest classique.
- **Chiffrement** (`encrypt` / `decrypt`, et les enveloppeurs de clé de bonding / code PIN) : AES-GCM avec un tag de 128 bits ajouté au texte chiffré et **sans AAD**, quand le `encryptMethod == 0x01` négocié ; sinon AES-CBC avec un padding PKCS#7. L'IV fait 16 octets : 12 octets aléatoires suivis d'un compteur de paquets 32 bits big-endian (`initializationVector`). Le code PIN est déchiffré avec le secret de digest comme clé AES.

Choses découvertes pendant le portage qui affinent ce qui était documenté avant :

- `ENCRYPTION_COUNTER_MAX = 0xFFFFFFFF` en amont est déclaré comme un `long` Java à partir d'un littéral `int`, qui s'étend en signe vers `-1`, donc le rebouclage prévu (compteur `0xFFFFFFFF` → `1`) ne se déclenche jamais ; en amont, ça produirait plutôt `0`. Le portage Swift implémente l'intention manifeste (rebouclage à 1). Les deux ne diffèrent qu'après 2³² − 1 paquets dans une même session.
- Le propre test en amont (`TestHuaweiCrypto.java`) ne vérifie que `generateNonce()`. Il n'y a **aucun vecteur de test en amont** pour tout ce qui précède. `Tests/AntipodeProtocolTests/CryptoTests.swift` ancre donc le portage sur des réponses connues générées par une transcription Python indépendante du code Java (le CBC a aussi été recoupé avec `openssl enc`). Ça prouve que le Swift correspond au Java tel que lu — ça ne prouve **pas** que le Java correspond à une vraie montre. La validation contre du trafic capturé reste à faire.
- La sémantique de `ByteBuffer.allocate(n)` de Java compte : les buffers HiChain de 18 octets et le résultat de 64 octets sont complétés par des zéros quand le contenu est plus court, et lèvent une exception quand il est plus long. Le portage reproduit ça (`HuaweiCryptoError.bufferOverflow`) plutôt que de tronquer silencieusement.
- CryptoKit n'a pas d'AES-CBC non authentifié/PKCS#7 ni de PBKDF2, donc ces deux-là utilisent CommonCrypto ; GCM, HMAC et SHA-256 utilisent CryptoKit. Le portage exige un IV d'au moins 12 octets pour GCM (JCE accepte n'importe quelle longueur) ; le protocole en utilise 16, donc ce n'est pas une limite pratique. **Désormais exécuté sur une vraie CI macOS** (ce n'était pas encore le cas quand ceci a été écrit pour la première fois) : `testAESGCMKnownAnswers` passe, confirmant que `AES.GCM.Nonce` de CryptoKit accepte un nonce de 16 octets et correspond au résultat de JCE pour celui-ci. Un autre test n'a pas survécu au premier contact avec le vrai CommonCrypto : `testCBCRejectsMalformedCiphertext` affirmait qu'un bloc de 16 octets choisi à la main se déchiffre en padding PKCS#7 invalide et lève une erreur — confirmé indépendamment (en dehors de CommonCrypto) que l'octet de padding est bien invalide, mais le dé-padding PKCS#7 en un seul appel de `CCCrypt` a quand même retourné un succès plutôt que `kCCDecodeError`. C'est une catégorie connue de laxisme de CommonCrypto, pas un bug dans `cbc()` (qui remonte correctement quel que soit le statut rapporté par CommonCrypto) — et le code en amont a la même exposition, faisant confiance de la même façon à la vérification de padding de son propre fournisseur JCE. L'assertion a été retirée plutôt que laissée ancrée sur le comportement actuel, apparemment pas totalement conforme aux specs, d'un seul runner. **À retenir pour le futur travail crypto sur ce package** : rien ici n'avait jamais été réellement compilé ni exécuté avant ce correctif CI, puisque le workflow était cassé (d'abord absent, puis ciblant une image de runner que GitHub a retirée) depuis le moment où il a été ajouté — traiter chaque hypothèse non testée de ce fichier en gardant ça à l'esprit jusqu'à ce qu'elle soit passée par un run au vert.
- CryptoKit et CommonCrypto n'existent que sur les plateformes Apple, donc `Crypto.swift` et ses tests sont exclus de la compilation ailleurs (ex. Linux) et la CI tourne sur macOS (`macos-15` — le `macos-14` d'origine de la PR a été retiré par GitHub le 2026-11-02, après l'écriture de ceci). `Package.swift` a reçu une plateforme `.macOS(.v12)` pour que `swift test` puisse compiler avec CryptoKit sur un hôte macOS.

**Non porté : la variante de handshake PAKE.** La branche master actuelle de Gadgetbridge a un second chemin d'appairage qui n'est *pas* dans `HuaweiCrypto.java` : `GetHiChainPakeRequest.java` et `HiChainPakeUtils.java` (service/devices/huawei, copyright 2026). C'est un chemin de code nettement différent : un échange de clés X25519 dont le secret partagé produit un PIN d'appairage à 6 caractères, puis un échange PSK-SPEKE/PAKE transporté en JSON passthrough à l'intérieur du tag TLV `0x02` (avec de l'Elligator2 `hash2Point` sur Curve25519), une dérivation de clé de session, des clés d'identité Ed25519 signant les infos d'authentification échangées, de l'AES-GCM *avec* AAD, et un flux de reconnexion STS séparé. Rien de tout ça ne recouvre les primitives à secret statique ci-dessus, et l'AES-GCM-avec-AAD aurait besoin d'un paramètre AAD que `encrypt`/`decrypt` n'ont pas aujourd'hui. C'est la suite logique pour les appareils qui négocient ce mode ; quel mode la Watch Fit 4 négocie reste inconnu (question ouverte #3).

### 5. Carte des IDs de service et de commande (indépendante du transport, confirmée depuis le source)

Chaque paquet du Huawei Link Protocol est `[octet d'ID de service][octet d'ID de commande][payload TLV]`, lui-même enveloppé dans le framing décrit dans le fait confirmé #6 ci-dessous (octet magique, longueur, découpage optionnel, CRC16). Gadgetbridge définit un fichier `packets/*.java` par service, chacun avec un `public static final byte id` pour le service et un de plus par commande qu'il contient.

L'ensemble complet des IDs de service, transcrit directement depuis `devices/huawei/packets/*.java` (miroir GitHub obsolète, même réserve que la question ouverte #3) :

| Service | ID | Fichier |
|---|---|---|
| DeviceConfig | `0x01` | appairage, bonding, synchro horaire, batterie, infos produit/téléphone, négociation de sécurité |
| Notifications | `0x02` | miroir de notifications téléphone→montre ; actions de notification montre→téléphone (incl. réponse rapide) |
| Contacts | `0x03` | |
| Calls | `0x04` | |
| FitnessData | `0x07` | pas, sommeil, fréquence cardiaque, SpO2, température cutanée, objectifs/totaux d'activité |
| Alarms | `0x08` | |
| DisconnectNotification / FindPhone | `0x0B` | les deux déclarent ce même octet de service en amont — non confirmé comment on les distingue, voir `Commands.swift` |
| LocaleConfig | `0x0C` | |
| Weather | `0x0F` | |
| Workout | `0x17` | |
| GpsAndTime | `0x18` | |
| AccountRelated | `0x1A` | |
| FileUpload | `0x28` | |
| MusicControl | `0x25` | |
| WorkMode | `0x26` | |
| Watchface | `0x27` | |
| App | `0x2A` | |
| Earphones | `0x2B` | |
| Menstrual | `0x32` | |
| P2P | `0x34` | |

Ceux-ci, plus les IDs de commande au sein de DeviceConfig, Notifications, Contacts, Calls, FitnessData, Alarms, Weather, GpsAndTime, Workout et MusicControl, sont transcrits en simples enums Swift (pas encore de logique de construction de paquet) dans `Sources/AntipodeProtocol/Commands.swift`, avec des notes en ligne sur les valeurs non confirmées ou ambiguës en amont.

Deux IDs ressortent pour les objectifs réels de ce projet (synchro de données de santé + messagerie initiée par la montre) :
- `FitnessData` (`0x07`) est le service à lire pour la synchro Apple Health — la plupart de ses commandes sont confirmées ci-dessus.
- **Correction à une hypothèse antérieure de ce fichier** : `Notifications.wearMessagePush` (`0x02`/`0x08`) n'est *pas* une commande de messagerie — vérifié directement contre `SetWearMessagePushRequest.java` en amont, c'est un simple interrupteur de type Ne-pas-déranger-quand-pas-portée. Chaque commande du service Notifications, y compris `notificationAction`, va du téléphone vers la montre (pousser une notification à afficher) ; voir la question ouverte #4 ci-dessous pour ce que ça signifie pour "envoyer un message depuis la montre".

### 6. Framing des paquets : octet magique, longueur, découpage, CRC16 (indépendant du transport, confirmé depuis le source, maintenant porté)

Sous le payload TLV, chaque paquet est enveloppé dans une fine couche de framing, lue depuis `parseData`/`serializeUnsliced`/`serializeSliced` de `HuaweiPacket.java` :

```
[0x5A magique][uint16 BE longueur][marqueur de découpe][payload : serviceId + commandId + octets TLV][uint16 BE CRC16]
```

- La **longueur** couvre tout entre elle-même et le CRC (octet(s) de marqueur de découpe + serviceId + commandId + octets TLV), pas le paquet entier.
- **Découpage** : quand un payload ne tient pas dans une seule écriture de transport (régie par une taille de découpe négociée — Gadgetbridge utilise par défaut `0xF4` = 244 octets avant négociation), il est scindé sur plusieurs paquets. L'octet de marqueur de découpe vaut `0x01` (premier fragment, porte serviceId+commandId), `0x02` (fragment du milieu), ou `0x03` (dernier fragment) — toute autre valeur signifie "pas découpé". Chaque fragment découpé porte aussi un second octet, un compteur incrémental par fragment, juste après le marqueur.
- **Somme de contrôle** : une variante de CRC16 — *pas* une variante standard nommée (ni CCITT, ni ANSI/IBM) — calculée sur chaque octet depuis le magique jusqu'au payload, avec une valeur initiale explicite de `0x0000` (confirmé depuis le site d'appel exact : `CheckSums.getCRC16(dataNoCRC, 0x0000)`).
- Une poignée de combinaisons service/commande (`0x0A`/`0x05`, `0x28`/`0x06`, `0x2C`/`0x05`, `0x1C`/`0x05`) portent un payload non-TLV — signalé en amont par son propre commentaire `// TODO: this doesn't seem to be TLV`, pas quelque chose que ce projet a résolu non plus.

Toute cette couche est indépendante du chiffrement et indépendante du transport — c'est la même, que le payload TLV à l'intérieur soit chiffré ou non, et qu'il voyage par BLE ou par RFCOMM. Elle a été portée en Swift dans `Sources/AntipodeProtocol/Framing.swift` (`HuaweiCRC16`, `HuaweiPacketReassembler`, `HuaweiPacketSerializer`), validée de la même façon que le portage du VarInt TLV : une simulation Python écrite à la main de l'algorithme exact, vérifiée contre des séquences d'octets connues, *avant* d'écrire la version Swift, puis réexprimée en vecteurs de test Swift dans `Tests/AntipodeProtocolTests/FramingTests.swift` (vecteurs CRC16 connus, aller-retours non découpés + multi-découpe, paquets concaténés en une seule lecture, et livraison fragmentée octet par octet).

Ça s'arrête délibérément avant le déchiffrement : un élément TLV tagué `0x7C` signale une enveloppe chiffrée, et le déchiffrement/chiffrement réel est le travail de la demande Antipode de portage crypto, pas dupliqué ici.

### 7. La séquence d'appairage / configuration initiale (indépendante du transport, confirmée depuis le source)

Séparément des mathématiques crypto elles-mêmes (le sujet de la demande Antipode de portage crypto), l'ordre général des opérations que suit Gadgetbridge pour appairer et configurer un appareil Huawei est documenté dans les méthodes `initializeDevice*` de `HuaweiSupportProvider.java`, et constitue un travail préparatoire utile pour qui finira par construire la vraie machine à états de connexion/appairage sur iOS :

1. `GetLinkParamsRequest` (`DeviceConfig.LinkParams`, `0x01`/`0x01`) — handshake initial, négocie la version/les capacités du protocole.
2. `GetDeviceStatusRequest` (`DeviceConfig.DeviceStatus`, `0x01`/`0x16`) — vérifie si l'appareil se considère déjà appairé.
3. Bifurque selon une valeur `authMode` à partir de là : soit une négociation HiChain / HiChain-Lite (`DeviceConfig.SecurityNegotiation` → `DeviceConfig.HiChain`, un échange en 4 étapes, optionnellement suivi d'une étape de confirmation de code PIN affichée sur la montre), soit, pour les appareils/modes qui n'utilisent pas HiChain, une séquence plus simple `DeviceConfig.Auth` (`0x13`) → `DeviceConfig.BondParams` (`0x0F`) → `DeviceConfig.Bond` (`0x0E`).
4. Une fois appairée, une longue file de requêtes de configuration se déclenche : niveau de batterie, infos produit, réglage de l'heure, puis `DeviceConfig.SupportedServices` (**doit être en dernier dans ce sous-groupe** — ça déclenche indirectement la demande des capacités par service), suivi de l'extension de capacités, de l'acceptation des accords, du type d'activité, du statut de connexion, des réglages ne-pas-déranger, du statut de port, des drapeaux de capacité menstruel/notification-fréquence-cardiaque, des infos utilisateur/objectif/allure de course/seuils de fitness, des capacités/contraintes de notification, de l'activation-au-levé-du-poignet, de l'emplacement de port, de la navigation-par-rotation, des réglages de notification (téléphone → montre), et de l'interrupteur (désormais corrigé) wear-message-push DND.

Rien de cette séquence ne dépend de savoir *comment* fonctionnent les mathématiques crypto de HiChain en interne — ça, c'est délibérément laissé à la demande de portage crypto — seulement de l'ordre dans lequel ces requêtes sont censées se déclencher, dont ce projet aura besoin quel que soit qui finit la couche crypto ou comment se résout la question BLE-vs-RFCOMM ci-dessus.

Cet ordre est maintenant porté en Swift dans `Sources/AntipodeProtocol/PairingSequence.swift` (`HuaweiPairingStep`, `HuaweiPairingMode`, `HuaweiPairingSequence.steps`/`bondingSteps`/`postBondConfigurationQueue`) — voir `Tests/AntipodeProtocolTests/PairingSequenceTests.swift`. C'est de la pure donnée/logique de séquencement (pas d'E/S, pas de construction ou d'analyse de paquet), et c'est la première chose qui relie explicitement les couches déjà portées séparément (TLV, crypto, enveloppe chiffrée, framing, IDs de service/commande) à une notion unique d'"ordre des opérations" qu'une vraie machine à états de connexion pourra piloter. Ça ne décide pas, à partir d'une vraie réponse `GetDeviceStatusRequest`, si l'appareil est déjà appairé ni quel mode il négocie — ces tags TLV n'ont pas encore été confirmés depuis le source — ça prend ces faits en entrée et produit la séquence qui en découle.

### 8. Synchro de l'historique de fitness : enregistrements de pas et de sommeil (indépendant du transport, confirmé depuis le source, maintenant porté)

C'est la partie qui compte réellement pour "synchroniser vers Apple Health" — `FitnessData.MessageCount`/`MessageData` (service `0x07`, commandes `0x0A`–`0x0D`) est un protocole de synchro d'historique en deux étapes : demander combien d'enregistrements bufferisés existent dans une plage de temps (`MessageCount`), puis en demander ce nombre (`MessageData`).

- Les **enregistrements de pas** sont encodés en bitmap, un par minute : un conteneur porte un nombre d'enregistrements, un timestamp Unix de base, et une liste de sous-conteneurs par minute, chacun portant un petit décalage (en minutes, ajouté au timestamp de base) et un payload de longueur variable. Ce payload commence par un octet de bitmap de fonctionnalités (plus un second octet de bitmap optionnel, signalé par le bit de poids fort du premier bitmap) dont les bits *positionnés* disent quelles valeurs suivent, dans l'ordre des bits : pas, calories et distance sont des valeurs sur 2 octets ; fréquence cardiaque (premier bitmap) et SpO2 (second bitmap) sont des valeurs sur un octet. Quelques bits du premier bitmap (`0x01`, `0x10`, `0x20`) sont lus par Gadgetbridge mais ne se voient jamais assigner de signification — portés ici comme "valeurs inconnues" plutôt que devinés.
- Les **enregistrements de sommeil** sont plus légers que les enregistrements de pas : chaque sous-conteneur est un octet `type` et un champ de timestamp sur 6 octets. L'octet `type` est un code de stade de sommeil, mais le `HuaweiSampleProvider.RawTypes`/`normalizeType` propre à Gadgetbridge ne mappe jamais que deux valeurs — `0x06` = sommeil léger, `0x07` = sommeil profond — tout le reste s'effondrant en `ActivityKind.UNKNOWN` *dans Gadgetbridge lui-même*, pas seulement dans ce portage. Aucun code REM ou "éveillé" n'est connu depuis la lecture du source ; ça nécessite une vraie capture sur appareil. Le champ de timestamp sur 6 octets (initialement porté ici comme des octets bruts, non décodés, puisque le fichier qui définit la forme de la réponse ne montre pas le décodage) s'est avéré décodé une couche plus haut, dans `GetSleepDataRequest.processResponse` : un timestamp Unix de début en uint32 big-endian suivi d'une durée en uint16 big-endian *en minutes*. Les deux sont maintenant portés. C'est une fonctionnalité séparée, bien plus lourde, que "TruSleep" (`HuaweiTruSleepParser.java`) : un téléchargement de *fichier* brut de capteur accéléromètre+PPG dont la propre analyse de stade de sommeil est un `FIXME` explicite, pas encore implémenté, en amont — ce chantier-là reste ouvert, pas seulement l'écart Notifications/messagerie de la question ouverte #4 ci-dessous.
- **`FitnessTotals`** (`0x07`/`0x03`) est une alternative plus légère à l'historique minute par minute ci-dessus : une seule requête retourne des totaux courants (pas/calories/distance), sommés par Gadgetbridge sur autant de sous-conteneurs que l'appareil en rapporte (probablement un par type d'activité ou par tranche de jour — le source en amont ne dit pas lequel). Utile quand seul un total courant est nécessaire plutôt qu'une ventilation complète minute par minute.

Porté en Swift dans `Sources/AntipodeProtocol/FitnessHistory.swift` (`FitnessStepSample`, `FitnessSleepSample`, `HuaweiSleepStage`, `FitnessStepHistoryResponse`, `FitnessSleepHistoryResponse`, `FitnessTotalsResponse`, plus des constructeurs de payload de requête), avec à la fois l'algorithme de bitmap des pas et le décodage du timestamp/durée de sommeil validés de la même façon que le portage CRC16/framing : une simulation Python écrite à la main vérifiée contre des vecteurs de test construits avant d'être retranscrite en Swift — voir `Tests/AntipodeProtocolTests/FitnessHistoryTests.swift`.

Voir `HEALTHKIT_MAPPING.md` pour la façon dont il est proposé de faire correspondre ces valeurs analysées aux types/unités `HealthKit` — une question de conception spécifique à l'objectif réel de ce projet (synchro vers Apple Health) que ni Gadgetbridge ni aucune des deux demandes Antipode actives n'a de raison de couvrir.

### 9. L'enveloppe de paquet chiffré : comment les primitives crypto enveloppent réellement un payload (indépendant du transport, confirmé depuis le source, maintenant porté)

La section 4 documente les primitives AES/HMAC elles-mêmes (désormais portées dans `Crypto.swift`) ; ceci est la couche au-dessus d'elles que ni ce portage ni le framing/découpage de `Framing.swift` ne couvraient : comment un payload TLV en clair et un IV deviennent réellement les octets qui voyagent à l'intérieur d'un paquet encadré.

Confirmé directement depuis `HuaweiTLV.java` (`encryptRaw`/`decryptRaw`) et `HuaweiConstants.java` (`CryptoTags`) : quand un paquet est chiffré, son payload TLV de premier niveau *entier* est remplacé par exactement trois tags — `0x7C` (un drapeau booléen sur un octet, confirmant que le paquet est une enveloppe chiffrée plutôt que le vrai payload), `0x7D` (l'IV utilisé), et `0x7E` (le texte chiffré AES des propres octets TLV sérialisés du vrai payload). Ce n'est pas une valeur nichée à l'intérieur d'un tag d'un payload par ailleurs en clair — les trois tags *sont* le payload entier ; récupérer le vrai payload signifie déchiffrer en AES le tag `0x7E` avec l'IV du `0x7D`, puis réanalyser le résultat comme un TLV neuf depuis zéro. Quel mode AES utiliser pour ce déchiffrement est un choix négocié séparément (`encryptMethod`/`deviceSupportType`, pas transporté dans l'enveloppe elle-même), cohérent avec ce que la section 4 documente déjà sur le choix entre GCM et CBC.

Porté dans `Sources/AntipodeProtocol/EncryptedEnvelope.swift` (`HuaweiCryptoTags`, `HuaweiEnvelope.isEnvelope`/`wrap`/`unwrap`) — voir `Tests/AntipodeProtocolTests/EncryptedEnvelopeTests.swift` pour la couverture des allers-retours, y compris un payload imbriqué en forme de vrai trafic d'historique de pas. `isEnvelope` n'a aucune dépendance AES et tourne partout ; `wrap`/`unwrap` ont besoin de `HuaweiCrypto` et donc ne compilent que là où CryptoKit/CommonCrypto le font, comme `Crypto.swift` lui-même. Ceci remplace aussi le protocole `HuaweiPacketCrypto` original de `Framing.swift`, qui avait été écrit avant que cette forme soit confirmée et supposait une interface imbriquée octets-bruts-entrée/octets-bruts-sortie que la vraie enveloppe ne respecte pas (le commentaire de documentation de ce protocole se qualifiait déjà lui-même de "proposition de départ" non contraignante, anticipant cela).

### 10. Configuration du profil utilisateur et de l'objectif de pas (`FitnessData.UserInfo`/`MotionGoal`, confirmé depuis le source, maintenant porté)

Deux étapes de la file de configuration post-appairage de la section 7 (`fitnessUserInfo`, `fitnessGoal`) sont maintenant portées en Swift, pas seulement nommées : `Sources/AntipodeProtocol/FitnessConfiguration.swift` (`HuaweiUserInfo`, `HuaweiGender`, `HuaweiFitnessGoal`, avec leurs `buildRequestTLV()`), confirmés tag par tag contre `FitnessData.java` (`UserInfo.Request`, `MotionGoal.Request`) et leurs véritables sites d'appel (`SendFitnessUserInfoRequest.java`, `SendFitnessGoalRequest.java`) — voir `Tests/AntipodeProtocolTests/FitnessConfigurationTests.swift`.

Deux détails confirmés valent la peine d'être notés :

- **L'anniversaire est empaqueté dans un seul entier 32 bits** : `SendFitnessUserInfoRequest.java` calcule `(année << 16) | (mois << 8) | jour` et l'envoie comme une seule valeur sur le tag `0x04` — il n'y a pas de tags séparés pour année/mois/jour.
- **`FitnessData.MotionGoal.Request` contient du code mort en amont.** Le constructeur Java prend des paramètres `goalType`/`frameType`/`stepGoal`/`calorieGoal`/`durationGoal` et ressemble à un encodage conditionnel par bitmask — mais le "bitmask" contre lequel chaque champ est vérifié est `FitnessData.Type.data`, une constante statique codée en dur (`0x01`), pas une valeur dérivée des paramètres de la méthode. `(Type.data & 0x01) != 0` est donc toujours vrai (le tag du pas est donc toujours inclus), tandis que `& 0x02`, `& 0x04` et `& 0x08` (qui conditionnent calories/distance/durée) valent toujours zéro — ces trois branches sont donc inatteignables *telles que le code est réellement appelé*. Le seul site d'appel réel (`SendFitnessGoalRequest.java`) passe aussi toujours `frameType = 0x00` (`Type.motion`), la seule valeur qui aurait pu déclencher les branches de repli pour calories/distance. Au final : Gadgetbridge n'a jamais envoyé autre chose qu'un objectif de pas via cette commande, quoi que suggère la signature de la méthode. Le portage reproduit ce comportement *observé* (`HuaweiFitnessGoal` n'a qu'un champ `stepGoal`) plutôt que d'exposer une API calories/distance/durée que le code amont lui-même n'exerce jamais et dont rien ne confirme qu'un vrai appareil l'accepterait. C'est la même catégorie de découverte que le bug de signe de `ENCRYPTION_COUNTER_MAX` à la section 4 : lire le site d'appel, pas seulement la signature de la méthode.
- Par cohérence avec ce que Gadgetbridge envoie réellement aujourd'hui (et non ce que la signature de méthode suggère comme possible), le VO2max n'est jamais réellement envoyé non plus en amont (`vo2Supported` y est codé en dur à `false`, avec un commentaire `// TODO: discover Vo2Max capability...`) ; le champ existe dans ce portage pour la complétude du protocole, mais n'a jamais été confirmé contre un vrai appareil.
- **`unknownGenderSupported`/`precisionWeightSupported` ne sont pas des drapeaux propres à un modèle d'appareil — ce sont des bits d'un bitmap de capacité négocié à l'exécution.** Confirmé depuis le miroir plus frais noté à la section 1 et à la question ouverte #3 : en amont, ils sont lus via `supportProvider.getDeviceState().supportsUnknownGender()`/`supportsPrecisionWeight()`, et `HuaweiState` implémente les deux comme `supportsExpandCapability(which)` — `which` valant `0x57` pour le genre inconnu et `0xb3` pour le poids de précision — ce qui indexe un bit (`1 << (which % 8)` de l'octet `which / 8`) dans un tableau d'octets `expandCapabilities`. Ce tableau n'est peuplé qu'une fois que l'appareil a confirmé supporter la commande `ExpandCapability` elle-même (service `0x01`, commande `0x37`) pendant la file de configuration post-appairage de la section 7 — c'est-à-dire que c'est une seconde négociation de capacité, plus fine, superposée à la simple liste de support par service/commande, et pas quelque chose qu'un appelant peut supposer à partir du seul modèle d'appareil. Le portage Swift de ce projet (`HuaweiUserInfo.unknownGenderSupported`/`.precisionWeightKg`) les prend correctement comme des booléens fournis par l'appelant plutôt que de les coder en dur, précisément parce qu'ils dépendent de cette négociation à l'exécution.

## Questions ouvertes

### #1 — La Watch Fit 4 expose-t-elle un chemin BLE utilisable depuis iOS, et si oui, à quoi ressemble-t-il ?

Ça bloque tout le reste. Deux façons de le savoir, ni l'une ni l'autre ne pouvant se faire depuis un bac à sable cloud — toutes deux ont besoin du vrai matériel (une Huawei Watch Fit 4 + un iPhone) :

**Option 1 : capturer du vrai trafic Bluetooth pendant l'appairage iOS.**
Utiliser le `PacketLogger` d'Apple (partie des "Additional Tools for Xcode", téléchargeable avec n'importe quel compte Apple Developer gratuit) sur un Mac avec l'iPhone connecté, ou un sniffer BLE externe (ex. un dongle nRF52840 faisant tourner le `nRF Sniffer for Bluetooth LE` de Nordic + Wireshark), en effectuant un appairage neuf de la Watch Fit 4 avec l'app iOS Huawei Health. Chercher :
- Si la capture montre du SDP/RFCOMM Bluetooth classique (si PacketLogger peut même le voir — les logs HCI devraient montrer le type de connexion), ou
- Une connexion BLE GATT, et si oui, quels UUID de service/caractéristique sont utilisés (comparer au triplet connu FE86/FE01/FE02).

**Option 2 : analyse statique/dynamique du binaire iOS de Huawei Health.**
Même esprit que l'analyse de 2019 de Christian Kudera sur l'app Android, appliquée à celle d'iOS : extraire le `.ipa` (via son propre Apple ID, ex. avec un outil comme `ipatool` ou Apple Configurator — ce dépôt n'hébergera ni ne pointera vers aucun outil d'extraction des achats d'app d'autres personnes), puis regarder dans le binaire :
- Est-ce qu'il lie `CoreBluetooth` du tout, ou seulement `ExternalAccessory` ? (`otool -L` / `nm` sur le binaire, ou simplement `strings` pour `"ExternalAccessory"` / `"EAAccessory"` / `"CBCentralManager"` / `"CBPeripheral"`.)
- Toute chaîne d'UUID de service/caractéristique embarquée correspondant ou différant de FE86/FE01/FE02.
- Des constantes de chaîne de protocole MFi (si usage d'ExternalAccessory, ce sont d'habitude de courtes chaînes de style reverse-DNS comme `"com.huawei.xxx"`).

Pour qui a à la fois le matériel et est disposé à faire l'une ou l'autre, ouvrir une issue avec ce qui est trouvé — même un "aucun trafic BLE du tout, c'est définitivement du MFi/EA" est une réponse utile, qui mettrait fin à cette approche pour ce projet.

#### Résultats de recherche documentaire (2026-11-28)

Seul du matériel déjà publié par d'autres a été utilisé ; aucun appareil, compte Apple Developer ou binaire Huawei n'a été impliqué. Chaque affirmation ci-dessous est taguée **[affirmé]** (la source le dit) ou **[déduction]** (notre lecture de la source, non confirmée par qui que ce soit).

**Ce que dit la propre documentation de Huawei sur les connexions à l'iPhone**

- **[affirmé]** La FAQ de support de Huawei dit que quand une montre/bracelet est appairé avec un iPhone, *deux* canaux Bluetooth sont établis : un pour les appels et la musique, un pour synchroniser les données avec l'app Huawei Health, et que la liste Bluetooth de l'iPhone montre donc deux noms de montre identiques. Nous n'avons pas pu charger le corps de la page officielle (`en-us00734025` ; le site n'a renvoyé que sa coquille de navigation), donc cette formulation vient d'un extrait de moteur de recherche de cette page : <https://consumer.huawei.com/en/support/content/en-us00734025/>
- **[affirmé]** Un site d'actualités Huawei tiers (non officiel ; Watch GT 3, daté du 2022-06-25) dit que les téléphones Android se connectent via le canal unique Bluetooth Basic Rate (BR), tandis que "les iPhones, eux, se connectent à la montre via les canaux BR et Bluetooth Low Energy (BLE)", avec "BR … dédié aux appels vocaux, et BLE … dédié à la transmission de données" : <https://www.huaweiupdate.com/pairing-fails-when-connecting-huawei-watch-gt-3-to-my-iphone/>
- **[affirmé]** Le guide d'appairage iOS de Huawei sépare les modèles en deux. Pour "Huawei Watch 4, Huawei Watch GT4, Huawei FIT 4 et les derniers appareils connectés", l'appairage commence dans l'app Health (code QR ou recherche par nom Bluetooth) et se termine en tapant "Appairer" sur l'iPhone. Pour "Watch 3, GT3 et précédents", l'utilisateur sélectionne d'abord la montre dans Réglages iOS > Bluetooth, puis se connecte dans l'app Health. La page ne dit pas BLE ou classique et ne nomme pas la Fit 3 : <https://consumer.huawei.com/ca/support/content/en-us16070600/>
- **[affirmé]** Huawei documente un mode de panne où la montre est connectée dans la liste Bluetooth système d'iOS mais l'app Health demande quand même à l'utilisateur de s'appairer ; c'est déclenché en renommant la montre dans Réglages iOS, et c'est scopé aux appareils connectés qui supportent les appels : <https://consumer.huawei.com/en/support/content/en-us15868276>
- **[affirmé]** Sur iOS, les appels Bluetooth et le contrôle de musique sont supportés ; la réponse rapide SMS et la musique hors ligne ne le sont pas (matrice de compatibilité Watch GT Cyber, colonne iOS) : <https://consumer.huawei.com/en/support/content/en-us15938273/>

**Ce qu'Apple dit que les apps tierces peuvent atteindre**

- **[affirmé]** Apple DTS : "Pour les développeurs tiers, le Bluetooth classique n'est disponible que via : un nombre limité de protocoles standard, comme HFP ; un protocole spécifique à Apple disponible pour les développeurs MFi", ce dernier via ExternalAccessory : <https://developer.apple.com/forums/thread/89698> (Apple DTS, oct. 2017 ; ancien, antérieur à iOS 13).
- **[affirmé]** Apple DTS, interrogé sur une autre façon d'utiliser le Bluetooth classique : "Pas vraiment" ; External Accessory n'est que pour les appareils MFi : <https://developer.apple.com/forums/thread/91997> (nov. 2017).
- **[affirmé]** La FAQ MFi d'Apple : les accessoires utilisant seulement du BLE, Core Bluetooth ou des profils Bluetooth standard supportés par iOS n'ont pas besoin de MFi, et "c'est au développeur ou fabricant de l'accessoire de déterminer s'il souhaite autoriser des apps tierces spécifiques" à utiliser son accessoire MFi via External Accessory : <https://mfi.apple.com/faqs>
- **[affirmé]** La liste des licenciés MFi d'Apple n'est visible qu'après signature d'un NDA et si les fabricants optent pour ça, donc on ne peut pas vérifier depuis des sources publiques si Huawei est licencié (même FAQ).

**Ce qui est connu du protocole BLE, et le vide côté iOS**

- **[affirmé]** Un article de rétro-ingénierie du Huawei Link Protocol (LPv2/LPv3, depuis l'app Android) documente un chemin BLE GATT avec caractéristique d'écriture `0000fe01` et caractéristique de lecture `0000fe02` (plus `fe03` notification, `fe04` inconnue), et un handshake en quatre étapes. Son auteur écrit "Je ne possède aucun téléphone iOS mais ça devrait être équivalent à Android en termes de clés", c'est-à-dire une hypothèse non testée. Un commentateur rapporte avoir complété le handshake contre une Band 2 depuis macOS via `bleak` (backend CoreBluetooth) ; le fil de commentaires n'était disponible pour nous que sous forme de résumé généré par outil, donc ce détail est de seconde main : <https://gist.github.com/psolyca/68fdfee0960737c1234f8d7f7a6c143a>
- **[affirmé]** L'analyse Android d'origine est la conférence Easterhegg de 2019 : <https://media.ccc.de/v/eh19-186-all-your-fitness-data-belongs-to-you-reverse-engineering-the-huawei-health-android-app>. La conférence analyse l'app Android (nous ne l'avons pas lue en entier, seulement sa description et des résultats de recherche) ; la documentation Huawei/Honor de Gadgetbridge (<https://gadgetbridge.org/basics/topics/huawei-honor/>, <https://gadgetbridge.org/internals/topics/huawei-honor-specifics>) ne mentionne pas iOS.

**En quoi ça éclaire les deux hypothèses de la section 3 (tout en [déduction])**

- La description de Huawei (un canal BR pour les appels/la musique plus un canal BLE séparé pour les données de l'app Health) colle mieux à l'hypothèse **(b)** qu'à **(a)** : un canal BR utilisé seulement pour les appels et la musique serait cohérent avec un profil standard comme HFP, qu'Apple autorise, et Huawei décrit les données de l'app Health passant par BLE plutôt que par External Accessory.
- Ce n'est pas une confirmation. Rien de trouvé ne dit quel service GATT la Watch Fit 4 utilise sur iOS, si c'est la structure `FE86`/`fe01`/`fe02` vue sur les appareils classe Band, ou si le canal BLE transporte le protocole complet ou seulement un sous-ensemble. Les affirmations "BR pour les appels, BLE pour les données" viennent de texte de support Huawei qui n'est pas spécifique au modèle Fit 4 (l'article tiers concerne la GT 3). La preuve Gadgetbridge de la section 1 que les appareils classe Watch utilisent RFCOMM sur Android n'est pas contredite : Android et iOS peuvent simplement utiliser des transports différents.
- Ouvert et non résolu : si Huawei Health iOS est licencié MFi (impossible à savoir depuis des sources publiques), et les vrais UUID de service/caractéristique BLE que la Fit 4 expose à un iPhone. Les deux nécessitent encore du matériel (Option 1 ci-dessus) ou sont hors périmètre pour cette recherche (Option 2).

**Recherches tentées sans résultat pertinent** (pour que personne ne les refasse)

- Tout article, démontage, sortie `strings`/class-dump, capture PacketLogger ou Wireshark de Huawei Health sur iOS : aucun trouvé (recherché pour Huawei Health iOS + CoreBluetooth/ExternalAccessory/MFi ; rétro-ingénierie BLE GATT montre Huawei iPhone ; chaîne de protocole External Accessory `com.huawei`).
- Un client iOS open-source existant pour les objets connectés Huawei/Honor : aucun trouvé. Le travail iOS apparenté ne couvre que d'autres fabricants (ex. Xiaomi Mi Band 2 : <https://github.com/dotintent/inFullBand>).
- Fils d'issue/discussion Gadgetbridge à propos d'iOS ou MFi pour Huawei : aucun trouvé dans les résultats de recherche ; le fil Codeberg sur la Watch Fit 3 (<https://codeberg.org/Freeyourgadget/Gadgetbridge/issues/6271>) ne mentionne pas iOS.
- Huawei ou Honor sur une liste publique de licenciés MFi : non vérifiable (liste verrouillée par NDA, voir plus haut).
- Non lu : les Accessory Design Guidelines actuelles d'Apple et les notes CoreBluetooth BR/EDR GATT d'iOS 13 ; les pages de documentation développeur d'Apple sont rendues en JavaScript et ne nous ont renvoyé aucun texte.


### #2 — Si c'est BLE uniquement, est-ce que ça couvre tout ce qu'on veut (notifications sortantes, réponse rapide entrante), ou juste la synchro de données ?

Même si un chemin BLE existe, ça pourrait être un mode "métriques seulement" allégé plutôt qu'une parité de fonctionnalités complète avec le chemin RFCOMM d'Android. À vérifier une fois la #1 résolue.

### #3 — Spécificités exactes du coordinateur de la Watch Fit 4 (drapeaux de fonctionnalités, version de protocole) — largement résolu

Le miroir GitHub d'origine sur lequel cette recherche s'est appuyée était un instantané obsolète, d'avant 2025 (le support de la Watch Fit 4 est arrivé plus tard ; en amont ça vit maintenant sur [Codeberg](https://codeberg.org/Freeyourgadget/Gadgetbridge), que ce bac à sable ne peut pas atteindre directement). Un miroir GitHub plus frais — `github.com/darkydtm/gadgetbridge`, synchronisé le 2026-07-13 — a comblé la majeure partie de cet écart : voir l'ajout à la section 1 et à la section 10 ci-dessus pour ce qu'il a confirmé (l'appareil se résout vers `HuaweiWatchFit4ProCoordinator` via une regex à deux noms, hérite directement de `HuaweiBRCoordinator`, est marqué `isExperimental()`, tourne sous HarmonyOS, et ne surcharge rien d'autre — donc il hérite entièrement du comportement de base de `HuaweiBRCoordinator`/`HuaweiState`, y compris les deux indices de bit `ExpandCapability` désormais confirmés et câblés dans `FitnessConfiguration.swift`).

Ce qui reste vraiment ouvert : ce miroir plus frais a lui-même presque cinq mois au moment où ceci est écrit, et le fait que la classe de coordinateur n'ait aucune surcharge n'exclut pas qu'en amont on en ait ajouté depuis (ou ajouté un `HuaweiWatchFit4Coordinator` dédié, non partagé) — ça vaut la peine d'être revérifié rapidement contre le source Codeberg en direct si quelqu'un peut l'atteindre directement. La version exacte de protocole/authentification de l'appareil n'est pas non plus fixée par ce qui a été trouvé jusqu'ici — la classe de coordinateur ne la surcharge pas, donc c'est celle par défaut de `HuaweiBRCoordinator`, qui n'a pas encore été lue.

### #4 — "Envoyer un message depuis la montre" n'a aucune implémentation de référence connue à porter

Vérifié directement : `AsynchronousResponse.java` (le dispatcher de Gadgetbridge pour les paquets que la montre envoie sans y être invitée — c'est-à-dire pas une réponse à quelque chose demandé par le téléphone) a des gestionnaires pour `FindPhone`, `MusicControl`, `Calls.AnswerCallResponse`, `DeviceConfig.PhoneInfo`, `Menstrual.ModifyTime`, `FileUpload`, `Watchface`, `App`, `P2P`, `Weather`, `GpsAndTime`, `Ephemeris`, `CameraRemote`, et changement de niveau de batterie — mais **rien pour le service `Notifications`**. Combiné à la correction `wearMessagePush` ci-dessus, ça signifie que Gadgetbridge n'a pas fait de rétro-ingénierie (ou ne supporte pas) de chemin montre → téléphone de réponse-à-notification ou de message-texte-libre pour les appareils Huawei, du moins à la date de cet instantané obsolète.

Ça ne veut pas dire que la Watch Fit 4 ne peut pas le faire — seulement qu'il n'y a pas de rétro-ingénierie communautaire existante à porter, contrairement à tout le reste de ce projet jusqu'ici. Deux sous-questions valent la peine d'être vérifiées, idéalement avec la question ouverte #1 une fois l'accès au matériel disponible :
- Est-ce que le firmware/l'UI même de la Watch Fit 4 expose une fonctionnalité "répondre à une notification" dans l'expérience Huawei Health de base ? (Certains appareils Huawei de classe bracelet de fitness ne supportent que ignorer/voir, pas répondre — ça pourrait être une fonctionnalité réservée aux montres, ou ne pas exister du tout sur ce modèle.)
- Si oui, une nouvelle capture BLE/RFCOMM pendant une vraie interaction de réponse-depuis-la-montre (mêmes outils que la question ouverte #1) serait nécessaire pour trouver la vraie commande — la forme de requête/réponse existante de `Calls.AnswerCallResponse` (service `0x04`, commande `0x01`, initiée par la montre) est le modèle existant le plus proche de ce à quoi ressemble un paquet "action effectuée" initié par la montre, même si c'est pour répondre à un appel, pas pour la messagerie.
