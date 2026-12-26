# App Store Metadata & Marketing Kit

The English (U.S.) [macOS 1.14.1 draft](https://appstoreconnect.apple.com/apps/6758281578/distribution/macos/version/inflight) uses build **160** from [eb6ad67](https://github.com/xcv58/ShortcutCycle/commit/eb6ad672bf3b7ccbcd40dab2e81486e3acc5cfe3). It includes the [menu bar and Settings changes](https://github.com/xcv58/ShortcutCycle/pull/94). The draft has the updated release notes, Groups and Menu Bar screenshots, and slower preview. Screenshots 1, 3, 4 and 6 retain their original assets and positions.

## Pricing
**Tier 4** ($3.99 USD) - One-time purchase

## App Name
ShortcutCycle

## Subtitle
Switch between apps you choose

## Promotional Text

Group the Mac apps you use together. Tap one shortcut to switch between them, or hold it to see your choices.

## What's New (1.14.1)
- Click a group in the menu bar to edit it directly in Settings.
- See how many apps are running in each group.
- Find groups more easily in the redesigned Settings sidebar.
- Fixed an issue where disabled shortcuts could become active after editing or importing settings.

## App Icon
`ShortcutCycle/ShortcutCycle/Assets.xcassets/AppIcon.appiconset/1024.png`

## Privacy Policy
[Privacy Policy](https://s.jenny.media/privacy/) (Source: `PRIVACY_POLICY.md`)

## Description

Switch between the Mac apps you use together with one keyboard shortcut per group.

Reading in Safari and taking notes? Put Safari and Notes in a Research group and assign Option-1. Tap it to move between the two, even when you have a dozen other apps open. Give your writing tools a different shortcut and switch back to Research when you need a reference.

Tap to switch, hold to preview

Tap a group’s shortcut to switch apps. Hold it to see your choices in a row or grid. Use the arrow keys to change the selection, then release the shortcut to bring the highlighted app forward. Prefer to switch without a preview? Turn it off in Settings.

Choose how each group works

- Running apps only is the default. Cycle through the apps that are already open. If none are running, ShortcutCycle opens the first app in the group.
- Choose “All apps (open if needed)” to include closed apps and open them when selected.
- Put a single app in a “Running apps only” group to show or hide it with the same shortcut.

Keep your setup handy

- Add apps directly from the Running Apps list or drag them in from Finder.
- Switch between browser profiles when your browser runs them as separate app instances.
- Restore an earlier setup from automatic backups or export your settings to move them to another Mac.

ShortcutCycle lives in the menu bar, supports 15 languages, and works without an account. Your groups and shortcuts stay on your Mac unless you export them.

## Keywords

keyboard,hotkey,shortcuts,launcher,menu bar,groups,toggle,workflow,automation,profiles,quick switch

## Support URL
https://s.jenny.media/support/

## Marketing URL
https://s.jenny.media

## Copyright
2026 Jenny Media LLC

---

## App Review Information

### Contact Information
* **First Name**: [Your First Name]
* **Last Name**: [Your Last Name]
* **Phone Number**: [Your Phone Number]
* **Email**: [Your Email]

### App Review Notes

ShortcutCycle runs in the Mac menu bar with no Dock icon. No account, sign-in, or Accessibility permission is required for app switching.

Test switching between two apps

1. Open Safari and TextEdit. Leave both running with a window open in each. The default “Running apps only” mode skips closed apps while another app in the group is running.
2. Launch ShortcutCycle. If Settings does not open automatically, click the ShortcutCycle menu bar icon and choose Settings.
3. In Groups, click +, type “Test” and press Return. Under Running Apps, click Safari and TextEdit to add both. Leave Cycling Mode set to “Running apps only”.
4. Click Keyboard Shortcut and record an unused combination such as Option-1. In General, make sure “Show HUD when switching” is on. Close Settings.
5. Tap the group shortcut to bring one of the two apps forward. Tap it again to switch to the other. Hold the shortcut to see the preview, then release it to activate the highlighted app.

Additional checks

- In General, assign a different unused shortcut to Settings Window. Try recording that same shortcut for the group. The recorder should explain the conflict and ask for a different shortcut.
- To test launching a closed app, change the group to “All apps (open if needed)” and quit TextEdit. Select TextEdit from the group preview to reopen it.
- To test showing and hiding an app, create a separate “Running apps only” group with one running app and its own shortcut. Tap the shortcut while that app is frontmost to hide it. Tap again to bring it back.

---

## Mac App Store media

The [release manifest](AppStoreRelease.json) lists the preview and six screenshots in the saved draft order.

### App preview

[ShortcutCycle.mp4](App%20Store%20Connect%20Assets/Preview%20Videos/ShortcutCycle.mp4) runs for 28.7 seconds at 1920 × 1080 and 30 fps. It shows switching between browsers and writing apps, creating a group, assigning a shortcut and navigating the Utilities grid. The stereo track is silent.

The Settings sequence runs from 7.67 to 24.13 seconds, including both transitions. The poster selected in App Store Connect shows Safari highlighted under “Release to switch” at 2.2 seconds (frame 66 at 30 fps).

### Screenshots

The six screenshots are 2880 × 1800 sRGB PNGs.

| Order | Filename | Headline |
| --- | --- | --- |
| 1 | `01-Browsers.png` | Three browsers. One shortcut. |
| 2 | `02-Groups.png` | Create your own groups |
| 3 | `03-Preview.png` | Hold to preview. Release to switch. |
| 4 | `04-Cycling.png` | Open apps automatically |
| 5 | `05-Menu-Bar.png` | Always within reach |
| 6 | `06-Backups.png` | Restore your setup anytime |
