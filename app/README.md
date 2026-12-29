# The app

Sends games from a phone to the cartridge and chooses the one that runs. Written in Flutter, for
Android and iPhone from the same source; it also runs on a Linux desktop, which is handy for trying it.

- finds cartridges in range and shows what their 14 slots hold, with the SHA-256 of each file
- sends a `.nes` file to a slot, after checking that the cartridge can run it
- runs, checks, replaces or erases a slot
- asks for the code printed on the cartridge before the first change, and remembers it; looking needs no code
- installs the two things a new cartridge needs: the program of the mapper chip
  (`hardware/cpld/mapper.svf`) and the loader (`loader/build/loader.bin`)

**It has not talked to a real cartridge yet**, because there is none. "Try without a cartridge" in the menu
of the first screen opens a cartridge that only exists in the app.

| File | What |
|---|---|
| `lib/src/protocol.dart` | the bytes of the [Bluetooth protocol](../docs/ble-protocol.md) |
| `lib/src/cartridge.dart` | the requests: upload, select, verify, erase |
| `lib/src/access.dart` | signs commands with the code of the cartridge |
| `lib/src/nes_file.dart` | checks a `.nes` file, by the same rules as the firmware |
| `lib/src/ble.dart` | the only file that knows the Bluetooth plugin |
| `lib/src/model.dart`, `*_page.dart` | the screens |
| `lib/src/fake_cartridge.dart` | a cartridge in memory, for the tests and for the demo |

## Building

With Flutter 3.50 or later:

```
flutter test
flutter run                          # on the connected phone, or: -d linux
flutter build apk
flutter build ios                    # on a Mac, with an Apple developer account
```

GitHub builds the app for both phones on every change (`.github/workflows/app.yml`). The Android package is
attached to each run. The iPhone build there is unsigned: it shows that the source compiles, but cannot
be installed. An iPhone takes only apps signed with an Apple account.
