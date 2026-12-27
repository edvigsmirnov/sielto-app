# Privacy policy

Last updated: 27 December 2026

Sielto is made by Edvig Smirnov, who is responsible for the data described here. Questions and requests: sieltoapp@gmail.com

## The short version

Everything you enter stays on your device unless you choose otherwise. Sielto has no account, no email, no phone number, no ads, no analytics and no telemetry. It reaches the network only for the features below, and only once you turn them on. On Android, the system's own backup can also copy the encrypted database: see Android backup below. With Settings → Fully offline on, the app reaches nothing at all.

## On your device

Your Spaces, entries, categories and notes live in a database on your device, encrypted with SQLCipher. Its key stays in your system's secure storage, or behind your passphrase on Linux without a keyring. The app's own settings, such as your name, the theme, the random user id and the email of a connected Google account, are stored on the device without encryption. The random user id is made when you first start the app. It names no one.

When something in the app fails, it adds a line to an error log on your device: the time, what failed, the kind of error and the place in the program, but nothing you entered. The app never sends this log. You can read and copy it in Settings → About Sielto → Error log.

## Cloud Spaces

A Space you set to Cloud syncs through Supabase, a hosted database in the EU (Frankfurt, Germany). Local Spaces are never sent there. For cloud Spaces the server holds:

- the random user id, and a sign-in for each of your linked devices
- each device's name (the phone model or the computer's name) and when it last synced
- the name you chose to show to the people you share a Space with
- the Space's title, settings, categories, schedules, entries and notes
- the names and roles you give other members, which only you see
- your IP address, which Supabase records in its own service logs, and which the app keeps for up to two days after a wrong device or invite code, to slow down guessing

The server can read these rows: they are encrypted on Supabase's disks and on the way there, but not with your own key. Everyone you share a Space with sees its contents, your shown name and when your devices last synced.

Payments and incomes dated more than 30 days in the past are deleted from the server every night. Your devices keep them. When you add a device, invite someone or choose "Sync again", the app uploads them once more, and the next night deletes them again. The server waits while a member of the Space has been away for 20 to 90 days, so that member doesn't lose entries they haven't synced yet.

## Linking devices

A device link code is stored only as a hash and expires after 5 minutes. Your recovery key passes from one device to the other encrypted for the receiving device, so the server never sees it.

## Google Drive backups

Only if you connect Google Drive. Sielto then saves a daily backup into a hidden app folder in your own Drive, which other apps can't see. Each backup is encrypted with your recovery key before it leaves the device, so Google can't read it. Sielto keeps your Google email on the device to show which account is connected. Google's privacy policy applies to your Google account.

## Android backup

When backup is on in the phone's settings, Android copies app data to your Google account, Sielto's included. The copy of the database is encrypted, and the key that opens it stays on the phone, so Google can't read your entries. On another phone your recovery key opens it. The app's settings are copied without Sielto's encryption, among them your name, the random user id and the email of a connected Google account. You can turn this backup off in the phone's settings. Fully offline in Sielto does not affect it.

## Holidays

Holidays for 204 countries are built into the app. For years beyond the built-in ones, the app asks date.nager.at for the public holidays of your chosen country, once you allow it. The request names the country and the year, and the service sees your IP address.

## Update checks

Only if you turn them on. Each time it starts, the app asks GitHub for the latest release, and GitHub sees your IP address. Updates download from GitHub too.

## Deleting your data

- An entry or a category you delete stays on the server marked as deleted, so your other devices learn of it. Entries then go with the 30-day rule above, and everything goes with its Space.
- Delete Space removes a cloud Space and everything in it from the server, for every member.
- Settings → Your devices → Unlink removes a device and its sign-in from the server.
- Settings → Security → Delete everything from the cloud removes your cloud Spaces, memberships, shown name and every device's sign-in from the server. This device keeps your Spaces as local ones.
- On Android, uninstalling the app removes everything on that device. On Windows and Linux, uninstalling removes only the program: to remove your data too, delete the folder `%APPDATA%\dev.edvig\sielto` on Windows or `~/.local/share/dev.edvig.sielto` on Linux.
- Drive backups stay in your Drive until you remove them, or disconnect Sielto in your Google account settings. A copy made by Android backup can stay in your Google account until you delete it there.

## Legal basis

- Cloud Spaces, linked devices and the other features you turn on: to provide what you asked for (GDPR Art. 6(1)(b)).
- Your IP address after a wrong code and in Supabase's service logs: the legitimate interest in keeping the service secure (GDPR Art. 6(1)(f)).

## Your rights

Under the GDPR you can ask to see, correct, export or delete your data, and you can complain to your data protection authority. Most of this you can do in the app: your data is on your device, Backup exports it, and the steps above delete it. Since there is no account, a request about server data has to include your user id, which the app shows under Settings → About Sielto.

## Processors

- Supabase, Inc. hosts the cloud database in the EU. It may process its service logs, which include your IP address, in other countries, under the EU's standard contractual clauses.
- Google LLC stores Drive backups, encrypted, in your own Drive, and the copies Android backup makes in your own Google account.
- Supabase receives nothing while you use only local Spaces. Google receives nothing while Drive backups and Android backup are off.

## Changes

A change to this policy ships with an app update and is listed in the release notes.
