# Security Policy

## Supported versions

Only the latest commit on `main` gets fixes.

## Reporting a vulnerability

Please don't open a public issue for a security problem. Report it privately on GitHub: open the repository's **Security** tab and choose **Report a vulnerability**.

Say what you found, how to reproduce it, and which Rex version you used.

## What the plugin can do

panes.rex runs inside your Rex server with your Rex configuration's rights. It reads the layout of the session an action runs in, reads each terminal's title, working directory, and foreground program to build its list, and moves and focuses panes in that session. It runs no commands, reads no files, and makes no network requests.
