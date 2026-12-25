# Application de diagnostic

*[English version](README.md)*

Une petite app SwiftUI pour sonder la Watch Fit 4 en BLE : liste des appareils,
connexion, journal des services et caractéristiques, envoi d'une requête
`LinkParams` et enregistrement de chaque octet reçu. Elle n'a pas encore été
essayée sur une vraie montre.

Elle a trois onglets (Montre, Santé, Journal) et utilise Liquid Glass à partir
d'iOS 26, avec des matériaux simples d'iOS 15 à 18. La CI la compile avec le SDK
iOS 26 ; le rendu n'a été vérifié ni sur un appareil ni sur un simulateur.

## L'installer sur un iPhone sans Mac

1. Sur GitHub : **Actions → Unsigned IPA →** dernière exécution verte →
   télécharger l'artefact `WatchDiagnostic-healthkit` et le décompresser.
2. Signer et installer le `.ipa` par USB avec
   [xtool](https://github.com/xtool-org/xtool) (1.26.0 ou plus récent, Linux ou
   Windows via WSL) : `xtool auth login`, puis
   `xtool install WatchDiagnostic-healthkit.ipa`. La signature d'un identifiant
   Apple gratuit dure 7 jours. Si l'installation échoue sur HealthKit, installer
   plutôt l'artefact `WatchDiagnostic-unsigned`.

## Apple Santé

La survie de HealthKit au sideload dépend de l'outil. D'après la lecture de leur
code le 22/12/2026 (non testé sur un appareil) :

| Outil (commit lu) | Demande HealthKit à Apple avec un identifiant gratuit |
| --- | --- |
| iloader, via `isideload` (`aa13fec`) | Non : seulement les groupes d'apps et la mémoire étendue |
| Impactor (`2ba32ea`), archivé le 04/12/2026 | Oui, si l'autorisation est dans le binaire |
| xtool (`6aa880a`) | Oui, si l'autorisation est dans le binaire |

Des retours d'autres projets indiquent que SideStore et Sideloadly la perdent aussi.

Pour tester, installer l'artefact `WatchDiagnostic-healthkit` (même app, signée
« ad hoc » pour que l'autorisation soit dans le binaire) avec xtool, puis
toucher **Tester l'accès** dans l'onglet Santé. Le journal dit si le profil de signature contient
HealthKit et si iOS a accepté la demande. Aucune donnée de santé n'est lue ni écrite.

## Tester

1. Fermer Huawei Health, ouvrir l'app, toucher **Rechercher la montre** dans
   l'onglet Montre et la choisir.
2. Attendre les deux abonnements, puis toucher **Test automatique**. Il envoie
   `LinkParams` sur chaque canal, sans puis avec le tag 0x06, et après une
   réponse demande l'état de l'appareil. Dans la séquence de Gadgetbridge, aucune
   des deux requêtes ne lance l'appairage ; aucune n'a été essayée sur une vraie
   montre. Les lignes **Bilan** du journal donnent le résultat. Les boutons
   d'envoi manuel sont toujours là.
3. Toucher **Copier le journal** dans l'onglet Journal. Il peut contenir des identifiants d'appareil :
   le vérifier avant de le partager publiquement. Le journal est enregistré sur
   le téléphone, il devrait donc rester après un plantage ou la fermeture de
   l'app ; **Effacer** le vide.
