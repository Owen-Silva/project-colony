# Running the friends server

One PC runs the world all the time. Friends join when they like, up to 6 colonies, and the world keeps their place.
It takes about 10 minutes to set up.

## You need

- A Windows 10 or 11 PC that stays on and online. While the server runs, Windows will not put the PC to sleep by
  itself. Still set Sleep to **Never** in Windows Settings, never press Sleep, and set the active hours of Windows Update
  to when you play: a restart for an update costs up to 3 minutes of play. On a laptop, set "closing the lid" to "Do
  nothing" in Power Options.
- To have the server back after a power cut, turn on "power on after power loss" in the PC's BIOS (each maker calls it
  something else), and do step 4 below.
- The game, the same version your friends have, **newer than v0.2.11**. With v0.2.11 or older, Stop Server, Restore
  Backup and the address do not work.
- The game in a place where it stays, like `C:\ProjectColony`. The server remembers where it is: after moving it, run
  **Change Game Or World.cmd**. If a blue "Windows protected your PC" box appears: More info, Run anyway.
- This `host` folder, copied to its own place on that PC, like `C:\ColonyServer`. Not Documents or the Desktop: OneDrive
  often copies those to the internet, and the logs in here hold the invite code. It is not in the game's zip. Open the game's
  releases page, and under the version you play download **Source code (zip)**. The folder is in it, under `tools`.
  Right-click the zip first, Properties, tick **Unblock**, OK, then unzip it. Else Windows asks about every file.

## Set up (once)

1. Open the game, click Multiplayer, make the world with **+ New world**, save, and close the game. (World already made on another PC? See "Move" below.)
   Do not pick the difficulty Hard for it: a friend who joins later starts from nothing and may not last.
2. Double-click **Start Server.cmd**. The first time it asks for the game file (drag `ProjectColony.exe` onto the
   window), which world to run, and the address friends join through: the public hostname of your tunnel, like
   `play.example.org`. Type it now, even if the tunnel does not run yet. No name at all yet? Press Enter, and set it
   later with **Change Game Or World.cmd**.
3. Wait for `The server is up. Invite code: XXXX-XXXX`. That is it. Leave the window open: closing it stops the server.
4. Optional: double-click **Start With Windows.cmd** and say yes. From the next restart the server starts by itself about
   half a minute after the PC turns on, even before anyone signs in. No window shows then: use **Status.cmd**.
   To try it: **Stop Server.cmd**, restart the PC, wait 2 minutes, then **Status.cmd**.

If the game crashes, the server starts again by itself in a few seconds.

## Let friends reach it

The server only listens on its own PC. A free Cloudflare Tunnel carries friends to it; nothing on your router changes.
If the tunnel already runs on this PC, skip this.

1. Open an administrator window on the host PC: Start, type `cmd`, right-click **Command Prompt**, Run as administrator.
2. Install cloudflared in it: `winget install --id Cloudflare.cloudflared`. Then close it and open a new one.
3. In the Cloudflare dashboard: Zero Trust > Networks > Tunnels, create a tunnel. A tunnel that was made by typing
   commands on a PC has no install command there: make a new one.
4. Its public hostname is `<YOUR-HOSTNAME>` and its service is `http://localhost:41730`. If an older tunnel has that name,
   delete the name's old DNS record first.
5. Copy the install command it shows for Windows and run it in the administrator window:
   `cloudflared.exe service install <YOUR-TUNNEL-TOKEN>`

The token is a password. Never post it, send it, or save it in this folder. Run the tunnel on one PC only.

Did you not type that hostname at the first start? Run **Stop Server.cmd**, then **Change Game Or World.cmd** (it asks for
the game and the world again: give the same ones), type it as the address, and start the server. A player's game signs each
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
| See who is on | Nothing: join the server in the game and open Players |
| Run another world | Stop Server.cmd, then Change Game Or World.cmd |

Always stop it with Stop Server.cmd, or **Stop server & Leave** in the game's pause menu. Closing its window
or pulling the plug also ends it, but without saving: up to 3 minutes are lost. Double-click **Start Server.cmd** and it
goes on from the last save.

A hosted world starts with the plain sky: one clock for everyone and storms over the whole world, as before v0.3.3. To turn
the real sun or live weather on: stop the server, open the world in the game (there you are the admin), type `/sun on` or
`/weather on` in the chat, save, close the game, and host it again. It can not be undone. A world you made under
Singleplayer has both on from the start and keeps them when you host it.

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

Everyone needs the same version. The server does not update itself, and a friend who updated can not join until you did.
So do it the day a new version comes out, when nobody is playing.

1. **Stop Server.cmd**
2. Open the game, click **Update**, wait until it is done, and close it.
3. If the server starts with Windows, restart the PC: it comes back without a window. If not, **Start Server.cmd**.
4. Tell your friends to update.

## Move the server to another PC

1. Stop the server on the old PC. If it starts with Windows there, run **Do Not Start With Windows.cmd**.
2. Open and close the game once on the new PC. Copy the world's folder (see above) into the same place on the new PC, then
   follow "Set up" there from step 2.
3. Move the tunnel: install it on the new PC and remove it from the old one (`cloudflared.exe service uninstall`).
4. The new PC is now the admin. To keep playing your own colony from your old PC, use a link code. On the new PC:
   **Join the Server**, Players, **Add another PC** at your old colony. On the old PC: Multiplayer, type the invite code,
   open "Moving to a new PC, or adding one?", type the link code there, Join. Never join from it with the invite code alone:
   that makes a second colony, and a PC with a colony can not be linked any more.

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
  **Stop Server.cmd** ends that too.
- **Friends read "Could not reach the host"**: check Status.cmd says RUNNING, then check the tunnel says Healthy. After
  a restart of the PC, start the server again unless it starts with Windows.
- **Friends read "Wrong invite code"**: send the code again. Status.cmd shows the right one. Another world has another code.
- **Friends read "This server does not know the address you joined through"**: run Change Game Or World.cmd and type the
  address they use, or add it after a comma.
- **A friend reads "Your player key on this PC was damaged"**: make a claim code for their colony and send it to them.
- **A new friend can not get in, but the others can**: a world has room for 6 colonies.
- **Friends read something about versions**: someone has to update.
- **"The world was NOT saved"**: the disk is most likely full. Delete something big, then start the server again.
- **Anything else**: the newest file in the `logs` folder says what happened. Do not post it: it has the invite code.

## Undo it all

1. **Stop Server.cmd**, then **Do Not Start With Windows.cmd**.
2. In an administrator window: `cloudflared.exe service uninstall`. Delete the tunnel in the Cloudflare dashboard.
3. Delete this folder. Your worlds stay where they are (see "Go back to a backup").
