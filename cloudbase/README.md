# PagePilot Feedback

All regions (iOS builds onward): `PagePilot -> Cloudflare Worker -> private Gmail inbox`. The worker limits requests by IP (5/minute), excludes instance IDs from email, and acknowledges only after the email service accepts the message.

Legacy builds (<= 130, Mainland China): `PagePilot -> pagepilotFeedback -> pagepilotUserFeedback` (CloudBase DB only, no Feishu).

Deploy the email worker separately from `edge/` using `wrangler deploy`. Provision `APP_SIGNATURE`, `MAIL_FROM` and `MAIL_TO` as Worker secrets. Use an enabled sender domain and a verified recipient. Keep addresses out of client code, responses and version control. Check an empty signed POST for `MESSAGE_REQUIRED` without sending mail.

## Local Checks

```sh
npm test
```

## Legacy CloudBase Deployment (Optional)

Configure `TCB_ENV_ID` and `TCB_REGION` and deploy from this directory:

```sh
tcb fn deploy pagepilotFeedback --httpFn --path /pagepilotFeedback
```

Endpoint: `https://beforeshow-d2g0gv0zz4cc249dc-1312569550.ap-shanghai.app.tcloudbase.com/pagepilotFeedback`. The HTTP gateway route must use type `6` (HTTP function), not type `1` (event function).
