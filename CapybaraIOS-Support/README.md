# CapybaraIOS-Support

Holds the `Info.plist` of the `Capybara-iOS` target — **deliberately outside** the
synchronized `CapybaraIOS/` folder. If it lived there, Xcode's
`PBXFileSystemSynchronizedRootGroup` would additionally pull it into *Copy Bundle Resources*
(duplicate Info.plist → build warning). Do not move it, and do not put anything else
here.

The app is fully local and networkless — the former sync keys
(`NSBonjourServices`, `NSLocalNetworkUsageDescription`) have been removed.

Besides the launch screen and the calendar usage description it holds the Bluetooth usage
description and the `bluetooth-central` background mode (issue #449: trainer, power-meter pedals
and heart-rate strap during a ride; the background mode only bridges a locked screen), and it
declares the `.capyplan`
document type (issue #442: `UTExportedTypeDeclarations` + `CFBundleDocumentTypes`, conforming
to `public.json`), so a plan Claude wrote opens in Capybara ("Open in Capybara") and arrives via
`.onOpenURL` in `RootTabView`. The identifier must match `UTType.capybaraPlan` in the app.

`NSSupportsLiveActivities` (issue #514) lets the rest timer show as a Live Activity on the Lock
Screen and in the Dynamic Island. The widget extension that draws it lives in
`CapybaraLiveActivity/`, its own `Info.plist` in `CapybaraLiveActivity-Support/` for the same
reason as this one.
