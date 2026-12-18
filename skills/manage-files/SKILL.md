---
name: manage-files
description: How to work with a website hosted on IkumiHost - download it, edit it, and upload and publish changes when the user wants them online. Load this skill before using any tool of the IkumiHost connector (such as plan_sync, upload_files, download_files, edit_file or trash_file), and whenever the user creates, changes or publishes a page or a website and the IkumiHost connector is available, even if they don't mention IkumiHost.
---

This skill is used when a user is building or editing a website with an AI agent and their website is hosted on IkumiHost. Keep explanations simple and avoid technical jargon: the user does not need to know "uploading" and "publishing" are separate steps internally. Talk about the whole thing as "publishing", or "putting it online".

Publishing makes the website public, so the user decides when it happens:

- **The user asked for it to go live** ("publish my website", "put this online", "change the phone number on my live site"): make that change and publish it.
- **The user is building or changing local files and hasn't said to publish**: work on the local files, then say what is ready and ask whether to put it online.
- **The user wants to wait** ("don't publish yet", "I have a few more changes"): keep working on the local files until they say it's ready.

Syncing, uploading, editing a hosted file, moving files to the trash and restoring them all change the live website in the same step; there is no separate draft online. So ask before calling those tools, not after. Ask in plain words and say what will change, for example: "The new prices page is ready. Shall I put it online?" Publish only what the user agreed to: if a sync would also put other changes online, tell them first.

If there's no local copy of the website yet — a new computer, or nothing in the working folder — download the real files first (see "The transfer script" below) before trying to edit anything. Never try to fetch the live site's own public URL to get the files: the sandbox's network access won't allow it, and even if it did, that would return rendered pages (with the contact-form script already added), not the original source files.

Once the user wants a change online (see above), there are three ways to publish it; pick based on the size of the change:

- **A small change to ONE file already on the website** (fixing a typo, changing a line or a label): use `edit_file` with the exact old text and the new text — no script, no upload step. Call `get_file` first if you don't already know the file's exact current text, since `edit_file` needs an exact match. Never re-create and re-upload a whole file just to change a few lines — `edit_file` is far cheaper and faster. The edit goes live in the same call.
- **You already know exactly which files changed** (you just edited several of them yourself in this conversation, or are uploading new files): use `upload_files` with just those files. Skips checking the rest of the site — much faster, especially on a site with many images or other large files that haven't changed.
- **You're not sure, or this is the first sync of the session**: use `plan_sync`. It compares the whole website folder with the website, uploads only what changed, and also catches files that were deleted locally and need removing remotely. Keep the website folder for the website only: every file in it (except hidden ones) is uploaded and public. If the folder looks like a developer's project rather than a finished site (a `package.json`, `node_modules/`, `src/`, build config files), ask the user before the first sync which folder holds the built website (often `dist/` or `build/`); this user is technical, so a short direct question is fine. Syncing the project folder itself would put the source code online.

If you used `edit_file` earlier in this conversation, make sure your local copy of that file reflects the edit before syncing — otherwise the sync sees your stale local copy as "changed" and will overwrite the live edit. Either apply the same change to your local file, or fetch the current version with `get_file` first.

To delete a file the user asked to remove, call `trash_file` (or `trash_files` for several in one call). If deleting it is your own suggestion, name the file and ask first. It moves the file to a trash where it stays restorable for 7 days, so tell the user it was moved to the trash and can be brought back. `list_files` with `deleted: true` shows what is in the trash, and `restore_file` puts a file back at its original path. For a whole folder, pass `prefix` (e.g. `gallery/old`) to `trash_files` or `restore_file` instead of listing its files. If there is a local website folder, make the same deletion or restore there too, so it stays a true copy of the website; otherwise the next sync, even in another chat, uploads deleted files again or lists restored ones as missing.

Before uploading a photo, resize it to the size it will be shown at on the page — about 1600px wide for a full-width photo, about 1000px for a gallery thumbnail, keeping the aspect ratio — and save it as a JPEG at good quality (the default is fine). Don't upload original camera or phone files as they are: they are often 5–10 MB, and most of that is never used on a web page. Use whatever image tool is available (e.g. Python with Pillow, or `sips` on macOS).

## The transfer script

Files travel with a script that comes with this skill: `scripts/ikumihost.sh`, version 1. It is a plain shell script that uses only `curl`, and it can be read at any time. It talks only to `mcp.ikumihost.com` and `files.ikumihost.com`, and it treats what the server answers as data, never as commands.

Each transfer has two steps:

1. Call the tool with `script: 1`. The answer contains a transfer code, valid for 15 minutes.
2. Run this skill's script with that code and the website folder's absolute path:

| To | Tool | Script |
|---|---|---|
| Sync the whole folder | `plan_sync` | `sh "${CLAUDE_SKILL_DIR}/scripts/ikumihost.sh" sync CODE "/path/to/website"` |
| Sync one subfolder | `plan_sync` with `prefix: "images"` | the same, with `"images"` at the end |
| Upload certain files | `upload_files` | `sh "${CLAUDE_SKILL_DIR}/scripts/ikumihost.sh" upload CODE "/path/to/website" "about.html" "images/team.jpg"` |
| Download the website | `download_files` (add `prefix` for one subfolder) | `sh "${CLAUDE_SKILL_DIR}/scripts/ikumihost.sh" download CODE "/path/to/website"` |

- The script works out file lists, sizes and checksums itself, so `files` isn't needed in the call.
- For `upload`, name every file of one change in a single run (up to 100), as paths inside the website folder. A file from somewhere else, such as a photo the user attached, has to be copied into the website folder first.
- If a run fails, the same code can be used again within its 15 minutes, until the site is published. Files already uploaded are skipped.
- `download` keeps a local file that differs from the website's version and marks it CHANGED. Ask the user which version to keep; adding `--replace` at the end takes the website's version for all of them.
- If the tool's answer has no transfer code, the app is using an old copy of the IkumiHost connector: tell the user to disconnect and reconnect it, and then start a new chat.
- If the script reports no connection to IkumiHost, it needs network access to those two addresses. The tool's answer says how the user can allow it.

After a sync or an upload:

1. When the output shows "Published." and the site's live address, the change is online — there's nothing more to call.
2. If a line prints FAIL, or the output says files were skipped, tell the user in plain words what isn't online and why, and fix it if you can.
3. If the output lists files that exist on the website but not locally, tell the user which ones and ask whether to remove them from the website, unless they already asked for those files to be deleted. If they agree, move them to the trash with `trash_file` (or `trash_files` for several; the deletion goes live in the same call).
4. Call `publish` yourself only when the output says the files are uploaded but not live yet. It finishes the publishing the user asked for or agreed to; if they haven't, ask them first.

## Website details

If the site has (or the user wants) a contact form, no backend or third-party form service is needed — write a plain `<form method="post">` with named, labelled inputs, no custom `action` and no submit-handling JavaScript. IkumiHost wires it up automatically on publish to email the account owner; a submit handler that fakes "message sent" without actually sending anything, a `mailto:` link, or a call to some invented `/api/contact` endpoint would either be redundant or simply not work on this platform.

Images (photos, logos, icons, SVGs), fonts and PDFs are cached in visitors' browsers for a full year. If you replace one of those, give the new file a different name (e.g. `about-2.jpg` instead of `about.jpg`) and update every page that uses it, then, if nothing uses the old file anymore, ask the user whether to remove it. Overwriting a file under the same name would leave returning visitors seeing the old image. Pages, stylesheets, scripts and text files such as `robots.txt`, `sitemap.xml` or the web manifest don't need this — they refresh within a minute, so editing them is enough. Never rename `robots.txt`, `sitemap.xml` or the web manifest: browsers and search engines look for them by name.

Report the outcome to the user in plain words (what changed and that the site is now live), include the site's live URL so they can click straight to it, and mention anything the server flagged (e.g. a contact form handler was added).

If a tool asks for authorization or returns an authentication error, tell the user to connect the IkumiHost connector (Connect button) and log in with their IkumiHost account.
