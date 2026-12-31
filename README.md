# Hands-free

Control your Mac with hand gestures, seen by its built-in camera. Made for following a recipe with messy hands: scroll, zoom, go back, and switch apps or windows without touching anything.

It's a small native menu bar app, written in Swift with Apple's own frameworks and no third-party libraries.

## Gestures

Hold up an open palm for half a second to wake it. The panel gets a blue border while a hand is in control.

| Do this | What happens |
|---|---|
| Point your index finger and stroke up or down | Scrolls, like a trackpad |
| Hand sideways, quick turn of the wrist left or right | Back or forward (browsers, Finder and Preview only) |
| Touch thumb and index, other fingers up, then raise or lower | Zooms in or out |
| The same pinch, moved right or left | Next or previous window of the same app |
| Hold up both palms | Opens the app switcher: flick left or right to move, make a fist to choose |
| Make a fist | Stops |

It also stops when your hand leaves for 3 seconds. Every gesture except scrolling can be turned off in the menu.

## Privacy

- **No images are saved.** Each camera frame is reduced to hand points in memory, then dropped. The panel draws only dots, never the picture.
- **No network.** The app runs in Apple's App Sandbox without network permission, so macOS blocks it from connecting.
- **No face detection and no microphone.**
- **The camera is off at launch.** It turns off after an hour (adjustable), and when the Mac sleeps or locks.
- **Built-in camera only.** It never uses a nearby iPhone.
- **Few keys.** It can scroll and press a short fixed list of shortcuts. It can't click or type text.

The optional recorders in the **Tuning** menu keep hand positions as numbers, in memory, until you clear them, turn the camera off or quit. They leave the app only if you choose Copy.

## Build it

You need a Mac with a built-in camera, macOS 13 or later, Apple silicon, and Apple's command line tools (`xcode-select --install`). Xcode isn't needed. So far it has only been run on one MacBook.

```bash
./app/build.sh
open app/build/Hands-free.app
```

Click the hand in the menu bar and choose **Turn Camera On**. macOS asks for two permissions:

- **Camera**, to see your hand.
- **Accessibility**, to send scrolling and shortcuts to other apps.

### Signing

The build uses basic ("ad hoc") signing, which needs no certificate. The drawback is that macOS may ask for both permissions again after you rebuild. If an old entry stops working, remove Hands-free from the list in System Settings and add it again.

To sign with your own certificate, create an executable `app/sign-local.sh`. It is called with the app and the entitlements file, and git ignores it:

```zsh
#!/bin/zsh
codesign --force --sign "Your certificate name" --entitlements "$2" "$1"
```

### Tests

```bash
./app/build.sh test
```

They use made-up hands and drawn images, not the camera, and press no real keys.

## Good to know

- **Tuned on very few hands.** Yours may need different limits: they are at the top of `ScrollEngine.swift`, `Gestures.swift`, `AppSwitcher.swift` and `WakeMachine.swift`.
- **The Tuning menu helps you find those limits.** It appears while the camera is on. It records your own scrolls, swipes and pinches as numbers you can copy, compares your relaxed hand with your fist, measures tracking, and counts accidental wakes while you cook.
- **Don't type while the app switcher is open.** Command is held down, so Q would quit an app. If the app crashes at that moment, tap the real Command key once.
- **A US-style keyboard layout is assumed** for the shortcuts.
- **False readings happen.** A curled hand against your chin or a thumbs up can look like a fist, and waving while it's active can count as a swipe.
- **Not measured:** battery use, a second display, and long sessions in a real kitchen.

## How it works

`Camera` → `HandTracker` (Apple Vision, 21 points per hand) → `Pose` → `WakeMachine` (who is in control) → `HandDriver`, which feeds `ScrollEngine`, `GestureDetector` and `AppSwitcher`. Only `ScrollSender` and `ShortcutSender` send anything to other apps.

## Licence

[MIT](LICENSE)
