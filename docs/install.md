# Install

## Server

You need Ubuntu or Debian with Apache, and PHP 8.1 or newer from its packages.

What Next needs a hostname of its own, such as `todo.example.com`. A folder on an existing site will not work, because agents look for sign-in details at the root of the hostname.

1. Add a DNS record for the hostname that points to the server.
2. On the server:

   ```sh
   git clone https://github.com/laffan/what-next.git
   cd what-next
   sudo server/deploy/install.sh todo.example.com America/Los_Angeles
   sudo apt install certbot python3-certbot-apache
   sudo certbot --apache -d todo.example.com
   sudo whatnext password
   ```

3. Open `https://todo.example.com/`. It should say that What Next is running.

The installer adds one Apache site and leaves the others alone. If Apache does not already use `mod_php`, it installs PHP-FPM and uses it for this site only.

| What | Where |
| --- | --- |
| Program and `config.php` | `/var/www/whatnext` |
| Database | `/var/lib/whatnext` |
| Daily backups, kept 14 days | `/var/lib/whatnext/backups` |
| Apache site | `/etc/apache2/sites-available/whatnext.conf` |
| Errors | `/var/log/apache2/whatnext-error.log` |

The backups are on the same machine as the database. Copy them elsewhere if you want protection against losing the server.

**Upgrade:** `git pull && sudo server/deploy/install.sh`

**Commands:** run `whatnext` with `sudo`.

```
whatnext password                      Set the owner password
whatnext token NAME [read,add,edit]    Create a token for a tool. Default: read,add
whatnext connections                   List devices, tools and connected agents
whatnext revoke ID                     Disconnect one of them
whatnext backup FILE                   Write a consistent copy of the database
whatnext restore FILE                  Replace the database with a copy
```

After a restore, the apps send back anything newer that they hold.

## Apps

You need Xcode 16 or newer. The apps run on macOS 14, iOS 17 and iPadOS 17 or newer.

1. Create `app/Config/Local.xcconfig`, which Git ignores:

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```

   The team ID is under Membership details at <https://developer.apple.com/account>.

   The bundle ID is `io.natelaffan.whatnext`, set in `app/Config/Settings.xcconfig`. To sign with an account that does not own it, add your own `BUNDLE_ID` to `Local.xcconfig`.

2. Open `app/WhatNext.xcodeproj`, choose the WhatNext scheme and your device, and run. Xcode registers the bundle IDs and the App Group on the first run.
3. In the app, open Settings and sign in with your server's address and password. Without a server the app works on that device alone.

To keep the Mac app in your Applications folder, so that it opens without Xcode, run this once Xcode can build it. Run it again after a change to the code:

```sh
app/install-mac.sh
```

It keeps your to-dos and sign-in. The copy that Xcode runs uses the same library, so close one before you open the other.

An app signed with a free Apple account stops opening after seven days and has to be installed again from Xcode. A paid developer account avoids that.

If ⌃Space already switches keyboard languages on your Mac, turn that shortcut off in System Settings, or turn Quick Entry off in the app's settings.

## Import from Things

Works with the database of a current Things 3. It is easiest on the Mac that has Things; sync brings the result to your other devices.

1. Quit Things.
2. In What Next, open Settings and choose Import from Things.
3. The window opens where Things keeps its data. Choose that folder, or the `ThingsData` folder inside it.
4. Check the numbers, then choose Import.

What Next reads a copy, so Things and its database stay as they are. Importing again adds only what is new and does not change what you already have.

Some things differ afterwards:

- The Trash is left out, including everything in a trashed project.
- Tags with the same name as one you already have are joined with it.
- A repeating to-do continues from its open copy. Projects, rules such as "the second Tuesday" and rules with an end cannot repeat the same way. The app lists these after the import.
- Paused repeating to-dos go to Someday.

On an iPhone or iPad, choose a copy of the `Things Database.thingsdatabase` folder from the Files app.
