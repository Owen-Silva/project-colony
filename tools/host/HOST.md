# Running the friends server

One PC runs the world all the time. Friends join when they like, up to 6 colonies, and the world keeps their place.
It takes about 10 minutes to set up.

## You need

- A Windows 10 or 11 PC that stays on and online. While the server runs, Windows will not put the PC to sleep by
  itself. On a laptop, closing the lid still does: set "closing the lid" to "Do nothing" in Power Options.
- The game, the same version your friends have, **newer than v0.2.11**. With v0.2.11 or older, Stop Server, Restore
  Backup and the address do not work.
- This `host` folder, copied to its own place on that PC, like `C:\ColonyServer`. Not Documents or the Desktop: OneDrive
  often copies those to the internet, and the logs in here hold the invite code. It is not in the game's zip. Open the game's
  releases page, and under the version you play download **Source code (zip)**. The folder is in it, under `tools`.
  Right-click the zip first, Properties, tick **Unblock**, OK, then unzip it. Else Windows asks about every file.

## Set up (once)

1. Open the game, make the world, save, and close the game. (World already made on another PC? See "Move" below.)
2. Double-click **Start Server.cmd**. The first time it asks for the game file (drag `ProjectColony.exe` onto the
   window), which world to run, and the address friends join through: the public hostname of your tunnel, like
   `play.example.org`. No tunnel yet? Press Enter, and set it later with **Change Game Or World.cmd**.
3. Wait for `The server is up. Invite code: XXXX-XXXX`. That is it. Leave the window open: closing it stops the server.
4. Optional: double-click **Start With Windows.cmd** and say yes. From the next restart the server starts by itself about
   half a minute after the PC turns on, even before anyone signs in. No window shows then: use **Status.cmd**.

If the game crashes, the server starts again by itself in a few seconds.

## Let friends reach it

The server only listens on its own PC. A free Cloudflare Tunnel carries friends to it; nothing on your router changes.
If the tunnel already runs on this PC, skip this.

1. In the Cloudflare dashboard: Zero Trust > Networks > Tunnels, open the tunnel (or create one).
2. Its public hostname is `<YOUR-HOSTNAME>` and its service is `http://localhost:41730`.
3. Copy the install command it shows for Windows and run it on the host PC as administrator:
   `cloudflared.exe service install <YOUR-TUNNEL-TOKEN>`

The token is a password. Never post it, send it, or save it in this folder. Run the tunnel on one PC only.

Then stop the server, run **Change Game Or World.cmd** and type that hostname as the address. A player's game signs each
join for the address it dialled. When the server knows its own, another server can not pass a friend's join on to yours
and play as them. More than one address: put a comma between them. If friends type a port after the name (like
`play.example.com:7777`), type it here too; a tunnel's name has none.

## Invite a friend

Send them the invite code (Status.cmd shows it). In the game: Multiplayer, type the code, Join. The code is only
needed the first time; after that the server knows their PC. It knows it by a key made on that PC, which never leaves it:
the server only gets the public half and a signature.
You join your own server the same way everyone does, or with **Join the Server** on the world. On the PC that hosts, you
are the admin and need no code.

The game goes to its own online address. A friend of another host starts it with that host's address instead:
`ProjectColony.exe -- --mp-url=wss://<address>`.

## Start, stop, check

| I want to | Double-click |
|---|---|
| Start it | Start Server.cmd |
| Save and stop it | Stop Server.cmd |
| See if it runs, the code, the last save, the backups | Status.cmd |
| Run another world | Stop Server.cmd, then Change Game Or World.cmd |

Always stop it with Stop Server.cmd, or **Stop server & Leave** in the game's pause menu. Closing its window
or pulling the plug also ends it, but without saving: up to 3 minutes are lost. Double-click **Start Server.cmd** and it
goes on from the last save.

## Go back to a backup

The server makes a backup every 30 minutes while people play. It keeps the newest 12, plus the last one of each day for
2 weeks. A backup holds the world, everyone's colonies and the invite code.

1. **Stop Server.cmd**
2. **Restore Backup.cmd**, and type the number of the date and time you want.
3. **Start Server.cmd**

A friend who first joined after that backup was made is new to it: they type the invite code again and land a new colony.
A restore keeps the invite code you use now. Everyone banned now stays banned, and nobody else is.
The world as it was before the restore is kept as a backup too, so you can undo it.
Backups are on the same PC. Once in a while copy the world's folder to a USB stick: press Win+R, paste
`%APPDATA%\Godot\app_userdata\Project Colony\worlds`, press Enter.

## Update the game

Everyone needs the same version, so do it when nobody is playing.

1. **Stop Server.cmd**
2. Open the game, let it update, and close it.
3. **Start Server.cmd**, and tell your friends to update.

## Move the server to another PC

1. Stop the server on the old PC. If it starts with Windows there, run **Do Not Start With Windows.cmd**.
2. Copy the world's folder (see above) into the same place on the new PC, then follow "Set up" there from step 2.
3. Move the tunnel: install it on the new PC and remove it from the old one (`cloudflared.exe service uninstall`).
4. The new PC is now the admin. To keep playing your own colony from your old PC, use Link another PC in the game.

Never run the same world on two PCs. They would become two different worlds.

## Old player keys

Worlds from before signed joins know each friend by an old key. The first time a friend joins with the new version, their
colony moves to their new key by itself. **Status.cmd** shows which colonies had not moved yet at the last start.
When everyone has moved (or a week later), turn old keys off. An old key was sent to every server its owner joined, so one
of those could still use it. Stop the server, open PowerShell in this folder, and run:

`powershell -ExecutionPolicy Bypass -File .\colony-host.ps1 -Setup -OldKeys off`

A friend who comes back after that needs a claim code from you (Players, Move to a new PC). `-OldKeys on` undoes it.

## Something is wrong

- **"The world is open in the game"**: close the game. The server tries again every 30 seconds.
- **Friends read "Could not reach the host"**: check Status.cmd says RUNNING, then check the tunnel says Healthy.
- **Friends read "Wrong invite code"**: send the code again. Status.cmd shows the right one.
- **Friends read "This server does not know the address you joined through"**: run Change Game Or World.cmd and type the
  address they use, or add it after a comma.
- **A friend reads "Your player key on this PC was damaged"**: make a claim code for their colony and send it to them.
- **Friends read something about versions**: someone has to update.
- **"The world was NOT saved"**: the disk is most likely full. Delete something big, then start the server again.
- **Anything else**: the newest file in the `logs` folder says what happened. Do not post it: it has the invite code.
