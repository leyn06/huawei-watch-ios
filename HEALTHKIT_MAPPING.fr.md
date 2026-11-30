[🇬🇧 Read in English](./HEALTHKIT_MAPPING.md)

# Faire correspondre les données de fitness à Apple Health

Ceci est un document de conception, pas encore du code implémenté. Il couvre
une question précise : une fois que `FitnessStepSample` / `FitnessSleepSample`
/ `FitnessTotalsResponse` (voir `FitnessHistory.swift`) ont été extraites de
la montre, comment leurs champs deviennent-ils des `HKObject` écrits via
`HKHealthStore` ? Rien ici ne touche au transport Bluetooth ni à la couche
crypto — ce sont des questions séparées, déjà suivies (voir `RESEARCH.md`).

C'est aussi, autant que je puisse le dire, la seule partie de ce projet que
ni Gadgetbridge ni aucune des deux demandes Antipode n'a de raison de
couvrir : Gadgetbridge cible Android, donc rien chez eux ne fait le lien
avec HealthKit, et les deux demandes Antipode sont cadrées respectivement
sur la couche crypto et sur la recherche BLE-vs-MFi. Ce document est un
travail de conception original, pas un portage.

## Une contrainte de plateforme qui façonne toute la conception

`Crypto.swift` (porté dans la demande de portage crypto désormais mergée) a
buté sur un vrai problème : il a besoin de CryptoKit/CommonCrypto, qui
n'existent pas sous Linux, donc sa CI a dû passer sur macOS (`macos-15` au
moment où ceci est écrit — `macos-14` a été retiré par GitHub peu après que
cette PR soit arrivée). HealthKit a le même type de contrainte, mais en pire :
**HealthKit n'existe pas du tout sur macOS** — uniquement sur iOS/watchOS/
visionOS. Un fichier qui fait `import HealthKit` ne peut être compilé par
`swift test` sur *aucun* runner CI que ce package pourrait raisonnablement
utiliser, macOS inclus, parce que `swift test` compile pour la plateforme
hôte, pas pour iOS.

Ça veut dire que le code qui touche à HealthKit ne peut pas vivre dans
`AntipodeProtocol` comme tout le reste de ce package, avec une couverture
XCTest complète. La conception ci-dessous se scinde délibérément en deux
couches, pour que seule la partie réellement impossible à tester le soit :

1. **Une couche de correspondance en Swift pur** (proposée :
   `Sources/AntipodeProtocol/HealthKitMapping.swift`, même package, sans
   aucun `import HealthKit`) qui transforme les échantillons de fitness déjà
   analysés en une représentation intermédiaire neutre — de simples
   structs/enums décrivant *quel* type de quantité/catégorie HealthKit,
   *quelle* valeur, *quelle* unité, *quelle* plage temporelle. C'est de la
   pure transformation de données, donc c'est entièrement testable avec la
   même approche `XCTest` + simulation Python que le reste de ce package,
   aussi bien sous Linux que sous macOS.
2. **Un adaptateur HealthKit fin**, qui vit dans la cible de l'app iOS (pas
   dans ce package SPM — ou, si une cible SPM séparée iOS-only s'avère plus
   propre, une cible dont rien de multiplateforme ne dépend), qui prend la
   représentation neutre de (1) et fait la traduction minimale et mécanique
   vers de vrais objets `HKQuantitySample`/`HKCategorySample` et des appels
   `HKHealthStore`. Cette partie ne peut pas du tout être exercée par
   `swift test` — il lui faut un vrai simulateur ou appareil iOS avec les
   entitlements HealthKit, c'est pourquoi elle est gardée aussi petite et
   simple que possible : des recherches dans des tables et des conversions
   d'unités, aucune logique de parsing, aucune logique métier. Tout ce qui
   contient de la logique doit plutôt aller dans la couche (1), précisément
   pour pouvoir être testé.

## Valeurs source confirmées et leurs unités

Elles viennent de la lecture directe du code de support Huawei de
Gadgetbridge (`service/devices/huawei/HuaweiSupportProvider.java`,
`service/devices/huawei/requests/GetStepDataRequest.java`,
`devices/huawei/HuaweiSampleProvider.java`), pas d'une convention supposée.
Le niveau de confiance est indiqué par champ — plusieurs sont des
conventions standard pour objets connectés que Gadgetbridge lui-même
n'énonce jamais explicitement, ce qui compte pour savoir à quel point leur
faire confiance sans un vrai appareil pour vérifier.

| Champ | Commande source | Unité | Confiance |
|---|---|---|---|
| Pas | `FitnessData` historique de pas / totaux | nombre | **Confirmé** — entier simple, aucune conversion nulle part en amont |
| Distance | `FitnessData` historique de pas / totaux | **mètres** | **Confirmé** — `HuaweiSupportProvider.addTotalFitnessData` le logue comme `"FITNESS total distance: {} m"` |
| Calories | `FitnessData` historique de pas / totaux | kilocalories ? | **Non confirmé** — le code de Gadgetbridge lui-même a un commentaire `// TODO: May actually be kilocalories` sur exactement ce champ. Ne pas supposer kcal sans d'abord vérifier contre le total de l'app Huawei elle-même sur un vrai appareil, pour la même période. |
| Fréquence cardiaque | `FitnessData` historique de pas | bpm | **Déduit** — convention standard pour les objets connectés (Gadgetbridge le stocke comme un simple octet, plage 0-255, cohérent avec bpm, mais aucun commentaire n'indique l'unité) |
| SpO2 | `FitnessData` historique de pas | pourcentage, entier 0-100 | **Déduit** — même réserve que pour la fréquence cardiaque. **Important pour l'adaptateur** : `HKUnit.percent()` attend une fraction 0.0-1.0, pas du 0-100, donc l'adaptateur divise par 100 — c'est un bug de décalage d'unité qui ne demande qu'à arriver si on l'oublie. |
| Stade de sommeil | `FitnessData` historique de sommeil | sans objet (catégoriel) | **Partiellement confirmé** — voir plus bas |
| Début/durée du sommeil | `FitnessData` historique de sommeil | secondes Unix / secondes | **Confirmé** — décodé dans `FitnessSleepSample.parse` (voir `FitnessHistory.swift`), correspondant exactement à `GetSleepDataRequest.processResponse` : timestamp de début en uint32 big-endian, durée en uint16 big-endian *en minutes* |

### Correspondance des stades de sommeil — ce qui est réellement confirmé

`HuaweiSampleProvider.RawTypes` de Gadgetbridge ne fait correspondre que
deux valeurs d'octet brutes :

- `0x06` → sommeil léger
- `0x07` → sommeil profond
- tout le reste → `ActivityKind.UNKNOWN` (Gadgetbridge lui-même fait ça —
  ce n'est pas un manque propre à ce portage)

Aucun code REM ou "éveillé" n'existe nulle part dans le support Huawei de
Gadgetbridge, alors que la plupart des trackers modernes rapportent au
moins ces quatre stades. Soit l'appareil envoie une granularité plus fine
que Gadgetbridge n'a simplement jamais pris la peine de décoder, soit non —
impossible de trancher à la seule lecture du code source. **Ça a besoin
d'une vraie capture sur appareil pour être résolu**, pas de creuser
davantage dans Gadgetbridge.

Correspondance `HKCategoryValueSleepAnalysis` proposée, délibérément
prudente vu ce qui précède :

| `HuaweiSleepStage` | `HKCategoryValueSleepAnalysis` |
|---|---|
| `.light` | `.asleepCore` |
| `.deep` | `.asleepDeep` |
| `.unknown` | `.asleepUnspecified` — **pas** une supposition sur du REM/éveillé ; ça dit "l'appareil a rapporté du sommeil mais on ne sait pas de quel type", ce qui est honnête vu les données disponibles |

Un échantillon `.unknown` n'est jamais discrètement abandonné ni fusionné
dans un stade connu voisin — même philosophie que `FitnessUnknownValue`
pour les données de pas : montrer ce qui n'est pas compris plutôt que le
cacher.

## Représentation neutre (couche 1) — implémentée

Maintenant construite, dans `Sources/AntipodeProtocol/HealthKitMapping.swift`
(tests dans `Tests/AntipodeProtocolTests/HealthKitMappingTests.swift`),
sans aucun `import HealthKit` :

```swift
public enum HealthKitSampleKind: Equatable {
    case stepCount
    case distanceWalkingRunning
    case activeEnergyBurned   // unité non confirmée, signalée au site d'appel, pas ici
    case heartRate
    case oxygenSaturation
    case sleepAnalysis(HuaweiSleepStage)
}

public struct HealthKitExportSample: Equatable {
    public let kind: HealthKitSampleKind
    public let value: Double?      // nil pour .sleepAnalysis (un échantillon de catégorie, pas de quantité) ;
                                    // déjà converti en unité sinon (ex. SpO2 en 0.0-1.0, pas en 0-100)
    public let start: Date
    public let end: Date           // == start pour les échantillons ponctuels (pas, calories, distance, FC, SpO2) ;
                                    // la vraie plage de sommeil pour sleepAnalysis
}

public enum HealthKitMapping {
    public static func map(_ sample: FitnessStepSample) -> [HealthKitExportSample] { ... }
    public static func map(_ sample: FitnessSleepSample) -> HealthKitExportSample { ... }
}
```

(La correspondance pour les pas ne prend pas de paramètre `date` séparé —
`FitnessStepSample.timestamp` le porte déjà, calculé pendant le parsing.)

Un `FitnessStepSample` se transforme en *plusieurs* `HealthKitExportSample`
(un par champ non-nil qu'il porte), car HealthKit n'a aucun type unique
d'"enregistrement de pas" qui regrouperait pas+calories+distance+FC+SpO2
ensemble comme le fait le format binaire de Huawei. Un enregistrement où
seuls des bits de bitmap inconnus/non assignés sont présents (voir
`FitnessUnknownValue`) donne un tableau vide — il n'y a volontairement pas
de cas `HealthKitSampleKind` pour "inconnu", pour qu'on n'invente rien
discrètement pour des données que ce projet ne comprend pas encore. Cet
éclatement est exactement le genre de logique qui doit vivre dans la couche
testable, pas dans l'adaptateur.

La partie encore à faire — la couche 2, le véritable adaptateur
`import HealthKit` qui transforme un `[HealthKitExportSample]` en vraies
écritures `HKQuantitySample`/`HKCategorySample` via `HKHealthStore` — n'est
pas implémentée. Elle a besoin d'une vraie cible d'app iOS (ou au moins
d'une cible SPM iOS-only) où vivre, ce que ce package n'est pas encore
configuré pour accueillir, et elle ne pourra pas être couverte par
`swift test` comme l'est la couche 1, où qu'elle finisse par vivre.

## Ce qui reste ouvert

- **Unité des calories** — a besoin d'une lecture sur vrai appareil
  recoupée avec l'app Huawei elle-même avant que l'adaptateur puisse choisir
  `HKUnit.kilocalorie()` en toute sécurité.
- **Codes de sommeil REM/éveillé** — a besoin d'une vraie capture sur
  appareil ; non résoluble à la seule lecture du code source de Gadgetbridge
  (voir plus haut).
- **Flux d'autorisation/entitlements** (`HKHealthStore.requestAuthorization`,
  chaînes de description d'usage dans Info.plist) — plomberie iOS classique,
  volontairement non conçue ici puisqu'elle n'a rien à voir avec les parties
  spécifiques à Huawei de ce projet.
- **Où la couche 2 vivra réellement** — cible d'app vs. cible SPM séparée
  iOS-only. Ça ne bloque pas l'écriture de la couche 1, ce pour quoi la
  couche 1 est le prochain chantier concret plutôt que ce seul document.
