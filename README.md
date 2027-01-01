<p align="center">
  <img src=".github/assets/banner.png" alt="Sielto" width="640">
</p>

<p align="center">
  <b>A simple space for complicated money.</b><br>
  Plan what you have to pay, and see what you can actually spend.
</p>

<p align="center">
  <a href="https://github.com/edvigsmirnov/sielto-app/actions/workflows/ci.yml"><img src="https://github.com/edvigsmirnov/sielto-app/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/platforms-Android%20%7C%20Windows%20%7C%20Linux-5b7a5e" alt="Platforms: Android, Windows, Linux">
  <img src="https://img.shields.io/badge/Flutter-3.50-213627?logo=flutter" alt="Flutter 3.50">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-8aa58c" alt="License: PolyForm Noncommercial 1.0.0"></a>
</p>

---

Sielto answers one question: **how much can I actually spend?** It takes the
money you have, subtracts everything you've planned to pay, including the bills
that only land at the end of the month, and shows you what's left.

It doesn't connect to your bank. You enter every figure yourself, so it works
the same for a salary, freelance income that comes and goes, or a trip with
friends.

Sielto is in testing before version 1.0. It runs on Android, Windows and Linux.
Apple platforms are out of scope for now.

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/desktop-dark.png"><img src=".github/assets/desktop-light.png" width="75%" alt="Sielto on a computer: the Dashboard with €1,186.90 left to spend, the Feed of payments and the Calendar, side by side."></picture>
  <picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/phone-dashboard-dark.png"><img src=".github/assets/phone-dashboard-light.png" width="23%" alt="The same budget on a phone: the Dashboard with €1,186.90 left to spend."></picture>
</p>

## Why Sielto

Sielto began with my own budget, which I kept in a spreadsheet. It was hard to
maintain and awkward to use on the go, and sharing it with family meant they
had to find their way around it too. Not everyone likes tables full of numbers.

So I decided to make an app for myself. Then I realised that, as a developer, I
could design it for many people: a family with a salary, someone with irregular
income, friends planning a trip.

You plan on the computer, where there is room to see everything, and check or
add a number on the phone. You can share a budget with family or friends, and
everyone sees the same figures.

I wanted it to be as simple as a calculator, with enough depth for a real
budget. It has no ads, no tracking and no AI features, and it needs no account.

"Sielto" is a word from an Italian dialect. It means "chosen".

## Three ways to budget

Each budget lives in its own Space, so home, a trip and freelance work don't
get mixed up. A Space has one of three types:

- **Regular income.** For a household with a salary or a stipend. Periods run
  from one payday to the next on their own, and a payday that lands on a
  weekend or a holiday moves to the next working day.
- **Flow.** For irregular income, or when you just want to see ahead. Start
  from the money you have now and watch how far it goes.
- **Budget.** For a goal or an event. Set an amount, a date or both, record
  what you spend, and see whether you're staying within it.

## What's inside

- **Dashboard.** One figure for what you can spend, explained in your own
  numbers.
- **Feed.** Every payment and income in date order, past and planned. A red
  line shows where the money would run out.
- **Calendar.** Day, week, month and year, with weekends, holidays and days of
  heavy spending marked. Public holidays for 204 countries are built in.
- **Analytics.** Where the money went, by category or by name, over any range
  of dates.
- **Regular payments and incomes.** Enter them once. Change one date, or
  everything from then on.

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/phone-feed-dark.png"><img src=".github/assets/phone-feed-light.png" width="30%" alt="The Feed: payments by date, the paid ones with a filled circle."></picture>
  <picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/phone-calendar-dark.png"><img src=".github/assets/phone-calendar-light.png" width="30%" alt="The Calendar: a month with income in green and spending in red on each day."></picture>
  <picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/phone-analytics-dark.png"><img src=".github/assets/phone-analytics-light.png" width="30%" alt="Analytics: a ring chart of spending by category, with rent as the largest part."></picture>
</p>

Before you save an expense, Sielto shows what it would leave you:

<p align="center">
  <img src=".github/assets/phone-add-expense.gif" width="260" alt="Adding “Coffee with Anna” for €12: the amount left to spend goes from €1,186.90 to €1,174.90.">
</p>

Sielto is available in English, German and Russian, in light and dark.

## Your money, your device

- **No account.** No email, no phone number. Even your name is optional.
- **Nothing is collected.** No telemetry and no analytics about you.
- **Encrypted and offline.** Your budgets live in an encrypted database on your
  device. You can lock the app with a PIN or biometrics.
- **Backups only you can open.** Save them to a file, or to your own Google
  Drive once a day. The recovery key that opens them is yours alone.
- **Shared only if you choose.** A Space set to Cloud syncs between your devices
  and the people you invite. The server can read the Spaces you put there.

What reaches the network, and only when you turn it on, is in the
[privacy policy](PRIVACY.md).

## Install

Every version is on the
[Releases](https://github.com/edvigsmirnov/sielto-app/releases) page. Open the
top one and pick the file for your system under Assets. Sielto can also tell you
about new versions once you allow it to check.

### Android 7 or newer

1. On the phone, download the file that ends in `.apk`.
2. Open it. If Android says that your browser isn't allowed to install apps,
   open the settings it offers and allow it.
3. Go back and tap **Install**.

### Windows 10 and 11

1. Download the file that ends in `-windows-setup.exe` and open it.
2. If Windows shows "Windows protected your PC", choose **More info**, then
   **Run anyway**. Windows shows this for apps without a paid signing
   certificate, and Sielto has none.

On some Windows 11 PCs, Smart App Control blocks unsigned apps and offers no way
to allow a single one. Sielto runs there only with Smart App Control turned off
in Windows Security, which removes that protection for every app.

The `-windows.zip` file runs without installing: unpack it and open
`sielto.exe`.

### Linux

The files are for 64-bit Intel and AMD processors, and for Ubuntu 22.04, Mint 21,
Debian 12, Fedora 36 or newer systems.

Every release uses the same file names, so first delete an older download of
Sielto from the folder. Then run the command for your system there:

| System | File | Command |
|---|---|---|
| Debian, Ubuntu, Mint | `.deb` | `sudo apt install ./sielto-app_amd64.deb` |
| Fedora | `.rpm` | `sudo dnf install ./sielto-app-x86_64.rpm` |
| Others | `.AppImage` | `chmod +x sielto-app-x86_64.AppImage && ./sielto-app-x86_64.AppImage` |

The `.tar.gz` file runs from any folder, and its `INSTALL.txt` lists what it
needs. Without a desktop keyring, Sielto asks for a password at each start.
The daily Google Drive backup then runs again only after you choose **Back up
now**, enter the recovery key and sign in.

## Help

- The [manual](MANUAL.md) shows the main tasks step by step. Shorter
  answers are in the app under Settings › Help.
- Questions, ideas and bugs:
  [Discussions](https://github.com/edvigsmirnov/sielto-app/discussions), or
  sieltoapp@gmail.com.

## Building

You'll need the Flutter SDK on `stable`. Android builds also need JDK 17 and
the Android SDK. Windows needs the Visual Studio C++ build tools, including the
ATL component. On Debian and Ubuntu, a build needs the packages `clang cmake
ninja-build pkg-config g++ libgtk-3-dev liblzma-dev libsecret-1-dev`.

```sh
flutter pub get
flutter run -d linux            # or: -d windows, -d <your android device>

flutter build apk --release
flutter build windows --release
flutter build linux --release
```

The checks to run before a change:

```sh
flutter analyze
flutter test
```

On Windows, enable Developer Mode first. Flutter needs it to create the plugin
symlinks, and every build fails without it.

### Linux packages

Releases carry a `.deb`, an `.rpm`, a `.tar.gz` and an AppImage. To build them
from a release bundle:

```sh
flutter build linux --release
tools/package_linux.sh 1.0.0 1
```

You'll need `dpkg-deb` and `tar`. `rpmbuild` and `appimagetool` are optional,
and their formats are skipped when they're missing. At runtime the app needs
GTK 3 and libsecret. libsecret keeps the database key in the desktop keyring,
and when there's no keyring the app asks for a password instead.

## License

Sielto is licensed under the
[PolyForm Noncommercial License 1.0.0](LICENSE): you may use, change and share
it for any noncommercial purpose. See [LICENSE](LICENSE) for the full terms.

### Name and logo

The licence covers the code, not the name. "Sielto" and the leaf logo mark the
builds published on this repository's
[GitHub Releases](https://github.com/edvigsmirnov/sielto-app/releases), and
may not be used on builds published anywhere else. A fork that ships builds
uses another name and another icon.
