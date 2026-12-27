# UnboundXI addon for Ashita v3

Bring your FFXI character to UnboundXI, or save a backup on your PC.

## Is it safe?

- It only reads. It can't change your character, items or gil.
- It only works while it's loaded in your game.
- Nothing is uploaded unless you type `/unbound export`.
- It never asks for your game password. You sign in on our website with Discord.

Ashita v3 can't upload files, so the addon uses `curl`, which comes with Windows. Your character and a website sign-in key sit in your Windows temp folder during the upload, then get deleted.

## What gets uploaded

Your character's name, ID, jobs, skills, spells, items, gil, currencies, key items, quests, missions, appearance and location, and the address of the server you play on.

Your original character isn't touched.

## Install

1. Download `unboundxi-ashita-3-<version>.zip` from [Releases](../../releases/latest).
2. Drag the `unboundxi-ashita-3` folder from the ZIP into Ashita's `addons` folder.
3. In game, type `/addon load unboundxi-ashita-3`.

## Bring your character to UnboundXI

1. Follow the checklist on your screen.
2. When it says **Ready!**, type `/unbound export`.
3. Sign in on the page that opens, check your character and import it.

You can only import a character once.

## Save a backup

Type `/unbound backup` to save a local backup in case the server you play on ever shuts down. It goes in `config\unboundxi\backups` in your Ashita folder. Nothing is uploaded.

## Other commands

- `/unbound checklist` shows or hides the checklist.
- `/unbound cancel` stops an upload.

## License

[GPL-3.0](./LICENSE)
