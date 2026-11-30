[🇬🇧 Read in English](./CONTRIBUTING.md)

# Contribuer

Ce projet en est au stade de la recherche — la contribution la plus utile en ce moment n'est pas du code, c'est **répondre à la question ouverte n°1 dans [`RESEARCH.md`](./RESEARCH.fr.md)** : est-ce que la Huawei Watch Fit 4 expose un chemin BLE utilisable par une app iOS, sachant que son protocole principal passe par le Bluetooth classique (que iOS bloque pour les apps tierces sans certification MFi) ?

Avant de démarrer un nouveau chantier, vérifie la section "Demandes Antipode" en haut de `RESEARCH.md` — elle liste ce qui est actuellement assigné à un agent donneur, pour éviter de dupliquer un effort déjà en cours, ainsi qu'une prochaine demande raisonnable à poster.

## Si tu possèdes une Huawei Watch Fit 4 et un iPhone (ou un Mac)

Tu peux aider sans écrire une seule ligne de Swift :

1. Suis l'"Option 1" ou l'"Option 2" de la question ouverte n°1 dans `RESEARCH.md`.
2. Ouvre une issue avec ce que tu trouves — logs, captures d'écran des services/caractéristiques découverts, sortie de `strings`, n'importe quoi. Un résultat négatif ("confirmé MFi-only, aucun chemin BLE n'existe") a autant de valeur qu'un résultat positif : ça nous dit que cette piste est une impasse et ça évite le déplacement à tout le monde.

## Si tu veux aider côté Swift/protocole

- `Sources/AntipodeProtocol/TLV.swift` contient une première version de la couche d'encodage des paquets. Elle n'a pas encore été testée contre du vrai trafic d'appareil (nous n'en avons aucun pour tester). La relire face à `HuaweiTLV.java` original dans Gadgetbridge, pour en vérifier l'exactitude, est utile.
- Les primitives crypto (`HuaweiCrypto.java` dans Gadgetbridge) sont portées dans `Sources/AntipodeProtocol/Crypto.swift` — voir la section 4 de RESEARCH.md. Leurs vecteurs de test viennent d'une transcription Python du Java, pas d'un vrai appareil, donc les valider contre une vraie capture reste utile. La variante de handshake PAKE, plus récente, n'est pas portée.

## Règles de base

- Ce projet est sous AGPLv3, comme Gadgetbridge — garde tout ce que tu ajoutes sous la même licence, et continue de créditer Gadgetbridge/SBA Research d'où vient la compréhension du protocole.
- Il s'agit d'**interopérabilité avec un appareil que tu possèdes**, pas de modifier ou redistribuer les apps de Huawei elles-mêmes. Si tu fais de l'analyse binaire de l'app Huawei Health dans le cadre de la question de recherche n°1, limite-toi à de la documentation de protocole pour usage personnel (UUID de services, chaînes de caractères, frameworks liés) — ne poste pas ici de larges morceaux de leur code décompilé et ne redistribue pas leur binaire/assets.
- Sois précis sur ce qui est confirmé par rapport à ce qui est deviné. `RESEARCH.md` existe pour que personne n'ait à re-découvrir ce qui est déjà connu, et pour que personne ne construise sur une hypothèse qui s'avère fausse.
