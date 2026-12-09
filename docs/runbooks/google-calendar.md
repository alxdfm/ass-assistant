# Google Calendar runbook

> Untested against Google (automated tests stub the Google client). See [ADR 0003](../decisions/0003-headless-google-oauth.md) for the design.

## 1. Google Cloud console (in your host browser)

1. Create a project.
2. Enable the Google Calendar API.
3. Configure the OAuth consent screen and add yourself as a test user.
4. Create an OAuth client of type **Desktop app**.
5. Download the JSON.

## 2. Credentials on the VM

Copy the file to the repo root as `credentials.json` (`scp` from the host to the VM), then
`chmod 600 credentials.json`. It is gitignored.

## 3. Login

1. In the VM: `npm run auth:google`. It prints the authorization URL and the tunnel command.
2. In a host terminal: `ssh -N -L 8085:127.0.0.1:8085 <user>@<VM_IP>`
   (use your `GOOGLE_OAUTH_PORT` if you changed it).
3. Open the printed URL in the host browser and approve.
4. A success page appears, and `token.json` is written with mode 600.

The callback server listens on `127.0.0.1` only and waits 5 minutes.

## Troubleshooting

- `invalid_grant`: delete `token.json` and run `npm run auth:google` again. Apps in "Testing"
  status expire refresh tokens after 7 days.
- Redirect fails: check the tunnel is up and the ports match.
- No refresh token: revoke the app in the Google account permissions page and log in again.

## Privacy

Event title and time are sent to Google. Scope is `calendar.events` only.
