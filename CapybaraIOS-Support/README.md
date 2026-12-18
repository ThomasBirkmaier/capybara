# CapybaraIOS-Support

Holds the `Info.plist` of the `Capybara-iOS` target — **deliberately outside** the
synchronized `CapybaraIOS/` folder. If it lived there, Xcode's
`PBXFileSystemSynchronizedRootGroup` would additionally pull it into *Copy Bundle Resources*
(duplicate Info.plist → build warning). Do not move it, and do not put anything else
here besides the target's entitlements (below), which stay out of the synchronized folder for the
same reason.

The app is fully local and networkless — the former sync keys
(`NSBonjourServices`, `NSLocalNetworkUsageDescription`) have been removed.

Besides the launch screen and the calendar usage description it holds the Bluetooth usage
description and the `bluetooth-central` background mode (issue #449: trainer, power-meter pedals
and heart-rate strap during a ride; the background mode only bridges a locked screen), and it
declares the `.capyplan`
document type (issue #442: `UTExportedTypeDeclarations` + `CFBundleDocumentTypes`, conforming
to `public.json`), so a plan Claude wrote opens in Capybara ("Open in Capybara") and arrives via
`.onOpenURL` in `RootTabView`. The identifier must match `UTType.capybaraPlan` in the app.

`NSSupportsLiveActivities` (issue #514) lets the rest timer (and since issue #962 the ride) show
as a Live Activity on the Lock Screen and in the Dynamic Island. The widget extension that draws it lives in
`CapybaraLiveActivity/`, its own `Info.plist` in `CapybaraLiveActivity-Support/` for the same
reason as this one.

`ITSAppUsesNonExemptEncryption` is `false` (issue #883): the app uses CryptoKit only for SHA-256
checksums, which export rules exempt, so App Store Connect doesn't ask about encryption for every
uploaded build. Revisit it if the app ever encrypts data itself.

`Capybara-iOS.entitlements` (issue #918) carries
`com.apple.developer.usernotifications.time-sensitive`: without it iOS ignores the rest timer's
`.timeSensitive` interruption level, and a Focus such as Do Not Disturb swallows "Rest over".
"Mac checks" fails when the built app lacks it.

Since issue #962 it also carries the App Group `group.com.thomasbirkmaier.capybara-ios`
(`com.apple.security.application-groups`), and so does the extension's
`CapybaraLiveActivity-Support/CapybaraLiveActivity.entitlements`: the app writes the "This week"
widget's snapshot (`WeekSnapshot`, a small JSON file) into the group's container, and the widget
reads it from there. It is a folder on the phone that only these two open; nothing goes over the
network and no `UserDefaults` are shared. The group's identifier is `WeekSnapshot.appGroupIdentifier`.
