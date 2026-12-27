# Datenschutzerklärung

Stand: 27. Dezember 2026

Sielto wird von Edvig Smirnov entwickelt. Edvig Smirnov ist für die hier beschriebenen Daten verantwortlich. Fragen und Anfragen: sieltoapp@gmail.com

## Das Wichtigste in Kürze

Alles, was Sie eingeben, bleibt auf Ihrem Gerät, solange Sie nichts anderes wählen. Sielto hat kein Konto, keine E-Mail-Adresse, keine Telefonnummer, keine Werbung, keine Nutzungsanalyse und keine Telemetrie. Die App greift nur für die unten genannten Funktionen auf das Netzwerk zu, und erst, wenn Sie diese einschalten. Unter Android kann auch das Backup des Systems die verschlüsselte Datenbank kopieren: siehe unten „Backup von Android“. Ist Einstellungen › Komplett offline eingeschaltet, greift die App überhaupt nicht auf das Netzwerk zu.

## Auf Ihrem Gerät

Ihre Bereiche, Einträge, Kategorien und Notizen liegen in einer Datenbank auf Ihrem Gerät, die mit SQLCipher verschlüsselt ist. Der Schlüssel bleibt im sicheren Speicher des Systems oder, unter Linux ohne Schlüsselbund, hinter Ihrem Passwort. Die Einstellungen der App selbst, etwa Ihr Name, das Design, die zufällige Nutzer-ID und die E-Mail-Adresse eines verbundenen Google-Kontos, liegen unverschlüsselt auf dem Gerät. Die zufällige Nutzer-ID entsteht beim ersten Start der App. Sie enthält keinen Namen.

Wenn in der App etwas fehlschlägt, ergänzt sie ein Fehlerprotokoll auf Ihrem Gerät um eine Zeile: Zeit, was fehlgeschlagen ist, Art des Fehlers und Stelle im Programm, aber nichts, was Sie eingegeben haben. Die App sendet dieses Protokoll nie. Lesen und kopieren können Sie es unter Einstellungen → Über Sielto → Fehlerprotokoll.

## Cloud-Bereiche

Ein Bereich, für den Sie „Cloud“ wählen, wird über Supabase synchronisiert, eine gehostete Datenbank in der EU (Frankfurt, Deutschland). Lokale Bereiche werden nie dorthin gesendet. Für Cloud-Bereiche speichert der Server:

- die zufällige Nutzer-ID und eine Anmeldung für jedes gekoppelte Gerät
- den Namen jedes Geräts (das Telefonmodell oder den Namen des Computers) und den Zeitpunkt seiner letzten Synchronisierung
- den Namen, den Sie den Personen zeigen, mit denen Sie einen Bereich teilen
- den Namen des Bereichs, seine Einstellungen, Kategorien, Zeitpläne, Einträge und Notizen
- die Namen und Rollen, die Sie anderen Mitgliedern geben und die nur Sie sehen
- Ihre IP-Adresse, die Supabase in eigenen Dienstprotokollen speichert und die die App nach einem falschen Geräte- oder Einladungscode bis zu zwei Tage lang aufbewahrt, um das Erraten von Codes zu verlangsamen

Der Server kann diese Daten lesen: Sie sind auf den Datenträgern von Supabase und auf dem Weg dorthin verschlüsselt, aber nicht mit Ihrem eigenen Schlüssel. Alle, mit denen Sie einen Bereich teilen, sehen seinen Inhalt, Ihren angezeigten Namen und den Zeitpunkt der letzten Synchronisierung Ihrer Geräte.

Zahlungen und Einnahmen, deren Datum mehr als 30 Tage zurückliegt, werden jede Nacht vom Server gelöscht. Auf Ihren Geräten bleiben sie erhalten. Wenn Sie ein Gerät hinzufügen, jemanden einladen oder „Noch einmal synchronisieren“ wählen, lädt die App sie noch einmal hoch, und in der nächsten Nacht werden sie wieder gelöscht. Der Server wartet mit dem Löschen, solange ein Mitglied des Bereichs seit 20 bis 90 Tagen abwesend ist, damit dieses Mitglied keine Einträge verliert, die es noch nicht synchronisiert hat.

## Geräte koppeln

Ein Code zum Koppeln eines Geräts wird nur als Hash gespeichert und läuft nach 5 Minuten ab. Ihr Notfallschlüssel wird für das empfangende Gerät verschlüsselt von einem Gerät zum anderen übertragen, der Server sieht ihn also nie.

## Backups in Google Drive

Nur, wenn Sie Google Drive verbinden. Sielto speichert dann täglich ein Backup in einem verborgenen App-Ordner in Ihrem eigenen Google Drive, den andere Apps nicht sehen können. Jedes Backup wird mit Ihrem Notfallschlüssel verschlüsselt, bevor es das Gerät verlässt, Google kann es also nicht lesen. Sielto speichert die E-Mail-Adresse Ihres Google-Kontos auf dem Gerät, um anzuzeigen, welches Konto verbunden ist. Für Ihr Google-Konto gilt die Datenschutzerklärung von Google.

## Backup von Android

Ist das Backup in den Einstellungen des Telefons eingeschaltet, kopiert Android App-Daten in Ihr Google-Konto, auch die von Sielto. Die Kopie der Datenbank ist verschlüsselt, und der Schlüssel dazu bleibt auf dem Telefon, Google kann Ihre Einträge also nicht lesen. Auf einem anderen Telefon öffnet Ihr Notfallschlüssel sie. Die Einstellungen der App werden ohne Verschlüsselung durch Sielto kopiert, darunter Ihr Name, die zufällige Nutzer-ID und die E-Mail-Adresse eines verbundenen Google-Kontos. Sie können dieses Backup in den Einstellungen des Telefons ausschalten. „Komplett offline“ in Sielto hat darauf keinen Einfluss.

## Feiertage

Die Feiertage von 204 Ländern sind in der App enthalten. Für Jahre, die darin fehlen, fragt die App die Feiertage des gewählten Landes bei date.nager.at ab, sobald Sie es erlauben. Die Anfrage nennt das Land und das Jahr, und der Dienst sieht Ihre IP-Adresse.

## Suche nach Updates

Nur, wenn Sie sie einschalten. Bei jedem Start fragt die App GitHub nach der neuesten Version, und GitHub sieht Ihre IP-Adresse. Auch Updates werden von GitHub heruntergeladen.

## Ihre Daten löschen

- Ein Eintrag oder eine Kategorie, die Sie löschen, bleibt als gelöscht markiert auf dem Server, damit Ihre anderen Geräte davon erfahren. Einträge verschwinden dann nach der oben genannten 30-Tage-Regel, alles andere zusammen mit dem Bereich.
- „Bereich löschen“ entfernt einen Cloud-Bereich mit seinem gesamten Inhalt für alle Mitglieder vom Server.
- Einstellungen › Ihre Geräte › Entkoppeln entfernt ein Gerät und seine Anmeldung vom Server.
- Einstellungen › Sicherheit › Alles aus der Cloud löschen entfernt Ihre Cloud-Bereiche, Ihre Mitgliedschaften, Ihren angezeigten Namen und die Anmeldungen aller Geräte vom Server. Auf diesem Gerät bleiben Ihre Bereiche als lokale erhalten.
- Unter Android entfernt das Deinstallieren der App alles auf diesem Gerät. Unter Windows und Linux entfernt es nur das Programm: Um auch Ihre Daten zu entfernen, löschen Sie unter Windows den Ordner `%APPDATA%\dev.edvig\sielto` oder unter Linux `~/.local/share/dev.edvig.sielto`.
- Backups in Google Drive bleiben dort, bis Sie sie entfernen oder Sielto in den Einstellungen Ihres Google-Kontos trennen. Eine Kopie, die das Backup von Android erstellt hat, kann in Ihrem Google-Konto bleiben, bis Sie sie dort löschen.

## Rechtsgrundlage

- Cloud-Bereiche, gekoppelte Geräte und andere Funktionen, die Sie einschalten: um bereitzustellen, was Sie angefordert haben (Art. 6 Abs. 1 lit. b DSGVO).
- Ihre IP-Adresse nach einem falschen Code und in den Dienstprotokollen von Supabase: das berechtigte Interesse an einem sicheren Dienst (Art. 6 Abs. 1 lit. f DSGVO).

## Ihre Rechte

Nach der DSGVO können Sie Auskunft über Ihre Daten, ihre Berichtigung, Übertragung oder Löschung verlangen und sich bei Ihrer Datenschutzbehörde beschweren. Das meiste davon können Sie in der App selbst tun: Ihre Daten liegen auf Ihrem Gerät, unter „Backup“ exportieren Sie sie, und mit den Schritten oben löschen Sie sie. Da es kein Konto gibt, muss eine Anfrage zu Daten auf dem Server Ihre Nutzer-ID enthalten. Die App zeigt sie unter Einstellungen › Über Sielto.

## Auftragsverarbeiter

- Supabase, Inc. hostet die Cloud-Datenbank in der EU. Die eigenen Dienstprotokolle, die auch Ihre IP-Adresse enthalten, kann Supabase in anderen Ländern verarbeiten; dafür gelten die Standardvertragsklauseln der EU.
- Google LLC speichert verschlüsselte Backups in Ihrem eigenen Google Drive und die Kopien, die das Backup von Android in Ihrem eigenen Google-Konto erstellt.
- Supabase erhält nichts, solange Sie nur lokale Bereiche verwenden. Google erhält nichts, solange Backups in Google Drive und das Backup von Android ausgeschaltet sind.

## Änderungen

Eine Änderung dieser Erklärung erscheint mit einem Update der App und wird in den Hinweisen zur Version genannt.
