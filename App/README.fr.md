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

## Tester

1. Fermer Huawei Health, ouvrir l'app, toucher **Rechercher la montre** et la choisir.
2. Attendre les deux abonnements, puis envoyer `LinkParams` sur FE01, puis sur
   FE05. Sans réponse, réessayer avec le tag 0x06 activé.
3. Toucher **Copier le journal**. Il peut contenir des identifiants d'appareil :
   le vérifier avant de le partager publiquement.
