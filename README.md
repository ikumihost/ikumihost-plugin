# IkumiHost plugin

Publish and manage a static website on [IkumiHost](https://ikumihost.com) from your AI assistant. You describe what you want, and the assistant builds or changes the website and puts it online. Hosting, a CDN, SSL and custom domains are handled by IkumiHost.

**We recommend keeping your website in a folder on your computer** and letting the assistant work there. You always have your own copy, you can look at changes before they go online, and you can pick up where you left off in a new chat.

**It also works without one.** The assistant can change text directly on the hosted website, or download the site into its own workspace for bigger changes. You can save a copy to your computer at any time: just ask the assistant to download your website.

You need an IkumiHost account. Sign up at https://ikumihost.com (the trial lasts 15 days).

## What the plugin contains

- **A connector** (`.mcp.json`) that points your assistant at the IkumiHost MCP server, `https://mcp.ikumihost.com/mcp`. The first time you use it, click **Connect** and log in with your IkumiHost account (OAuth 2.1 with PKCE). The plugin stores no credentials.
- **A skill** (`skills/manage-files/SKILL.md`) that teaches the assistant the publishing workflow: which tool to use for a small edit, a few changed files or a full sync, when to ask you before publishing, how to prepare images, and how contact forms work.
- **A transfer script** (`skills/manage-files/scripts/ikumihost.sh`) that the assistant runs to send your website's files to IkumiHost or fetch them. It is a short, commented shell script that needs only `curl`, and it installs nothing.

## What it does, and what it sends

Small text changes are made directly on the hosted website. For everything else, the files are uploaded from the folder the assistant is working in:

1. The assistant asks the IkumiHost connector for a transfer code, which is valid for 15 minutes and only for your website.
2. It runs the plugin's transfer script with that code and that folder. The script sends IkumiHost a list of the files (paths, sizes and MD5 checksums), and IkumiHost answers which ones differ from the website, with a presigned upload link for each.
3. The script uploads those files straight to IkumiHost's storage. When every upload has succeeded, it publishes the site and prints your live address.

What the script does and doesn't do:

- It contacts two addresses only, `mcp.ikumihost.com` and `files.ikumihost.com`, both written at the top of the script.
- It never runs anything the server sends. The server's answers are lists of files and text to show.
- When uploading, it only reads that folder, and it sends only files from the list it made itself. Hidden files, such as `.env` or `.git`, are never sent (except the public `.well-known` folder).
- When downloading, it only writes inside the folder you chose, and it keeps a local file that differs from the website's version unless you choose to replace it.

The assistant is told to ask you before putting changes online or deleting files, unless you already asked for that.

Other tools list, read, edit (exact text replacement), delete (to a trash where files stay restorable for 7 days) and restore files in your own site only. Your files can never reach another customer's site, and nobody else's files are reachable from yours.

Contact forms: on publish, any page with a `<form>` gets a small script from `api.ikumihost.com` that emails submissions to your account address.

## Allow network access in Claude

When Claude works with your files, its workspace blocks network access by default, and uploads and downloads need it. Allow only these two addresses in Claude's settings:

- `mcp.ikumihost.com`: starts each file transfer and publishes the site when it finishes
- `files.ikumihost.com`: where your website's files are sent and fetched

IkumiHost needs nothing else: keep the sandbox on, and don't allow all websites.

The current steps (Claude renames these settings from time to time) are at [ikumihost.com/help/allow-internet](https://ikumihost.com/help/allow-internet).

## Support

https://ikumihost.com · admin@ikumihost.com
