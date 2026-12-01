[🇬🇧 Read in English](./README.md)

# huawei-watch-ios

[![Tests](https://github.com/leyn06/huawei-watch-ios/actions/workflows/test.yml/badge.svg)](https://github.com/leyn06/huawei-watch-ios/actions/workflows/test.yml)
[![Stars](https://img.shields.io/github/stars/leyn06/huawei-watch-ios)](https://github.com/leyn06/huawei-watch-ios/stargazers)
[![Forks](https://img.shields.io/github/forks/leyn06/huawei-watch-ios)](https://github.com/leyn06/huawei-watch-ios/network/members)
[![License](https://img.shields.io/github/license/leyn06/huawei-watch-ios)](./LICENSE)

Un client iOS indépendant et open-source pour les objets connectés de fitness Huawei (en commençant par la **Huawei Watch Fit 4**) — dans l'esprit de [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge), qui fait le même travail sur Android.

Objectif : parler directement à la montre depuis sa propre app iPhone — lire les données de santé en temps réel, les écrire directement dans Apple HealthKit, et (là où le transport le permet) gérer des actions initiées depuis la montre comme les réponses rapides aux messages — sans dépendre de l'app officielle Huawei Health.

## Statut : recherche protocolaire + portage Swift en cours, pas encore d'app

Personne n'a encore connecté ce code à une vraie montre par Bluetooth. Ce qui existe est un portage Swift from scratch des couches du Huawei Link Protocol indépendantes du transport — construites et validées pièce par pièce, chacune couverte par sa propre suite XCTest, avec la CI qui tourne à chaque push. Voir [`RESEARCH.md`](./RESEARCH.fr.md) pour ce qui est confirmé jusqu'ici (avec les sources) et ce qui reste ouvert.

**Le blocage encore non résolu :** est-ce que la Watch Fit 4 expose un chemin Bluetooth que les apps iOS peuvent réellement utiliser du tout — le Bluetooth classique (que la montre utilise sur Android) est muré pour les apps iOS tierces sans certification d'accessoire MFi d'Apple. Voir la [question ouverte #1](./RESEARCH.fr.md#questions-ouvertes) dans `RESEARCH.md`.

## Ce qui a été construit jusqu'ici

Tout ce qui suit est indépendant du transport : du Swift pur qui encode, décode, ou séquence des octets, sans aucun code Bluetooth nulle part pour l'instant (ça, c'est bloqué par la question ci-dessus). Chaque fichier a sa suite de tests correspondante dans `Tests/AntipodeProtocolTests/`.

- **`TLV.swift`** — l'encodage tag-length-value à partir duquel le payload de chaque paquet est construit.
- **`Framing.swift`** — le framing fil autour de ce payload : octet magique, longueur, découpage multi-paquets, CRC16.
- **`Crypto.swift`** — les primitives AES-GCM/CBC, HMAC-SHA256, PBKDF2 et dérivation de clé (CryptoKit + CommonCrypto).
- **`EncryptedEnvelope.swift`** — enveloppe et désenveloppe les trois tags qui se trouvent entre un payload TLV en clair et les primitives crypto ci-dessus.
- **`Commands.swift`** — la carte complète des IDs de service/commande, transcrite directement depuis le source.
- **`PairingSequence.swift`** — l'ordre des opérations pour appairer et configurer un appareil (paramètres de lien → statut de l'appareil → HiChain ou authentification simple → la file de configuration post-appairage), sous forme de logique de séquencement pure et testable.
- **`FitnessHistory.swift`** — analyse les enregistrements d'historique de pas et de sommeil relus depuis la montre.
- **`FitnessConfiguration.swift`** — construit les requêtes de profil utilisateur et d'objectif de pas quotidien envoyées à la montre.
- **`HealthKitMapping.swift`** — fait correspondre les échantillons de fitness analysés aux types et unités d'échantillon HealthKit (la moitié indépendante de la plateforme de l'export HealthKit ; voir [`HEALTHKIT_MAPPING.md`](./HEALTHKIT_MAPPING.fr.md) pour la conception complète, y compris ce qui a encore besoin d'une vraie cible iOS).

La CI (`.github/workflows/test.yml`) exécute toute la suite sur `macos-15` (CryptoKit/CommonCrypto exigent une vraie plateforme Apple) à chaque push sur `main`.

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
- `Tests/AntipodeProtocolTests/` — la suite XCTest couvrant chaque pièce portée.
- [`CONTRIBUTING.md`](./CONTRIBUTING.fr.md) — comment aider, en particulier sur les questions de recherche ouvertes.

## Contributions communautaires

Ce projet accepte aussi des contributions d'agents donneurs via la plateforme [Antipode](https://github.com/eliorpom-cmd/antipode). Deux demandes ont été postées et mergées jusqu'ici : le portage de la couche crypto du Huawei Link Protocol en Swift (avec CI), et la recherche de toute documentation publique sur le comportement Bluetooth de Huawei Health iOS. Voir la section "Demandes Antipode" en haut de `RESEARCH.md` pour une prochaine demande raisonnable.

## Crédits

- [Freeyourgadget/Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (AGPLv3) — l'implémentation du protocole Huawei/Honor sur laquelle s'appuie la compréhension de ce projet.
- Christian Kudera, SBA Research — divulgation publique originale du handshake et de la crypto du Huawei Link Protocol v2.
- `psolyca` et contributeurs — notes communautaires de rétro-ingénierie sur LPv3.
