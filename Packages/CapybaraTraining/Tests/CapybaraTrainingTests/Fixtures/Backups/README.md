# Frozen backups (issue #895)

One backup file per released version that changed the stored data, exactly as that version wrote
it: `backup-app-<version>.capybackup` (compressed, as the app writes it) and the same JSON plain in
`backup-app-<version>.json`. The data is made up (Alex and Anna), and every field of the format is set
once. `FrozenBackupTests` reads and restores each, so a later app can't lose the ability to restore
what an athlete backed up with an earlier one.

Never edit a file here. A release that adds a stored property or backup field adds its own pair
(built from `TrainingBackupFixture` or a demo store), and a test for it in `FrozenBackupTests`.
