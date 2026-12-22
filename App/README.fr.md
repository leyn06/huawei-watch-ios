# Application de diagnostic

*[English version](README.md)*

Une petite app SwiftUI pour sonder la Watch Fit 4 en BLE : liste des appareils,
connexion, journal des services et caractéristiques, envoi d'une requête
`LinkParams` et enregistrement de chaque octet reçu. Elle n'a pas encore été
essayée sur une vraie montre.

## L'installer sur un iPhone sans Mac

1. Sur GitHub : **Actions → Unsigned IPA →** dernière exécution verte →
   télécharger l'artefact `WatchDiagnostic-unsigned` et le décompresser.
2. Signer et installer le `.ipa` avec Sideloadly ou SideStore (les deux
   demandent un ordinateur pour la première installation). La signature d'un
   identifiant Apple gratuit dure 7 jours.

## Apple Santé

La survie de HealthKit au sideload dépend de l'outil. D'après la lecture de leur
code le 22/12/2026 (non testé sur un appareil) :

| Outil (commit lu) | Demande HealthKit à Apple avec un identifiant gratuit |
| --- | --- |
| iloader, via `isideload` (`aa13fec`) | Non : seulement les groupes d'apps et la mémoire étendue |
| Impactor (`2ba32ea`) | Oui, si l'autorisation est dans le binaire |
| xtool (`6aa880a`) | Oui, si l'autorisation est dans le binaire |

Des retours d'autres projets indiquent que SideStore et Sideloadly la perdent aussi.

Pour tester, installer l'artefact `WatchDiagnostic-healthkit` (même app, signée
« ad hoc » pour que l'autorisation soit dans le binaire) avec Impactor, puis
toucher **Tester l'accès**. Le journal dit si le profil de signature contient
HealthKit et si iOS a accepté la demande. Aucune donnée de santé n'est lue ni écrite.

## Tester

1. Fermer Huawei Health, ouvrir l'app, toucher **Rechercher la montre** et la choisir.
2. Attendre les deux abonnements, puis envoyer `LinkParams` sur FE01, puis sur
   FE05. Sans réponse, réessayer avec le tag 0x06 activé.
3. Toucher **Copier le journal**. Il peut contenir des identifiants d'appareil :
   le vérifier avant de le partager publiquement.
