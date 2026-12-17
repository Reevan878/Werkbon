# Conflicten bij het opslaan van een werkbon

## De regel

Een werkbon heeft een versienummer. De app onthoudt met welke versie iemand een bon heeft geopend.

Bij opslaan stuurt de app dat versienummer mee. De server slaat de wijziging alleen op als:

- de gebruiker de auteur van de bon is;
- de bon op de server nog `concept` of `afgewezen` is;
- de bon op de server nog dezelfde versie heeft als waarop de wijziging is gebaseerd.

De server controleert dit en slaat de wijziging in één keer op. Elke wijziging op de server verhoogt het versienummer, ook een statuswijziging door de planner.

Klopt een van de drie punten niet, dan gebeurt er niets:

- klant, omschrijving, uren en materiaal blijven zoals ze op de server staan;
- de status verandert niet;
- de statusgeschiedenis krijgt geen nieuwe regel;
- de gebruiker krijgt een melding dat de bon intussen is gewijzigd of ingediend en dat de wijziging niet is opgeslagen.

Er is geen knop om het conflict te negeren of toch te overschrijven. De gebruiker herlaadt de bon, bekijkt de actuele gegevens en voert de wijziging opnieuw in.

Een bon die al is ingediend, goedgekeurd of gefactureerd, kan nooit via deze opslag worden overschreven. Ook niet als het versienummer toevallig gelijk is. Alleen een afgewezen bon of een concept kan worden aangepast, en dan alleen door de auteur.

## Drie voorbeelden

### 1. Alleen de app is gewijzigd

De monteur opent een concept met versie 4 en past de uren aan. Er is intussen niets op de server veranderd: de bon staat nog op versie 4 en is nog concept.

Bij opslaan kloppen auteur, status en versie. De wijziging wordt opgeslagen en de bon krijgt versie 5.

### 2. Alleen de server is gewijzigd

De monteur heeft een concept met versie 4 openstaan. De planner stuurt de bon intussen terug naar concept met een reden. Daardoor staat de bon op de server op versie 5.

De monteur slaat daarna de oude pagina op. De app stuurt versie 4 mee, maar de server heeft versie 5. De opslag wordt geweigerd. De plannerwijziging en de reden blijven staan. De monteur ziet de melding en herlaadt de bon.

Hetzelfde gebeurt als de bon op de server al is ingediend of goedgekeurd. Dan is hij niet meer bewerkbaar en wordt de opslag ook geweigerd.

### 3. Allebei gewijzigd

De monteur bewerkt een concept met versie 4. Terwijl hij dat doet, wijzigt een andere sessie de bon op de server. De server staat daardoor op versie 5.

Als de monteur daarna opslaat, ziet de server dat de basisversie niet meer klopt. De opslag wordt geweigerd. De servergegevens blijven staan. De monteur ziet dat zijn wijziging niet is opgeslagen en moet herladen en opnieuw aanpassen.

## Wat niet verandert

- De planner en eigenaar beoordelen nog steeds via de bestaande statusregels. Goedkeuren, afwijzen, terugzetten en factureren lopen niet via deze opslag.
- De app verandert nooit zelf de status bij het opslaan van bonvelden.
- De planner wordt niet geblokkeerd omdat de monteur offline is. De server weet niet dat iemand lokaal aan het bewerken is. Het conflict wordt ontdekt op het moment dat de oude versie wordt opgeslagen.
- Deze regel gaat over het opslaan van een verouderde of vertraagde versie vanuit de app. Volledig offline bewerken van bestaande bonnen valt hier niet onder.
