# Privacy

InkFlux is built so that your notes stay yours.

- **No telemetry.** The app sends no analytics, crash reports or usage data.
- **No accounts.** You do not sign up for anything to use InkFlux.
- **Your notes are files.** They are `.onf` files in a folder on your device.
  On Android that folder is private to the app for now, so other apps cannot
  see it and uninstalling InkFlux deletes it. Turn on Nextcloud sync or export
  your notes if you want a copy elsewhere.
- **No Android backup.** InkFlux turns off Android's automatic backup, so your
  notes are not copied to Google's backup. The backup is up to you: Nextcloud
  sync or export.
- **Nextcloud sync is optional.** If you turn it on, the app talks only to the
  Nextcloud server whose address you enter, and it sends your notes and your
  login to that server. Nothing goes to Heine Studios or to any other third
  party.
- **The Nextcloud app password** is kept in the system keystore (the Android
  Keystore, or the Secret Service on Linux). It is never written to the
  settings file or into a note.
- **Permissions.** On Android the app asks for network access only, for
  Nextcloud sync.
- **Sharing and export.** When you export or share a note or a PDF, it goes
  where you send it. InkFlux does not see or control that.

Questions or concerns: open an issue at
https://github.com/Powerbambus/inkflux/issues.
