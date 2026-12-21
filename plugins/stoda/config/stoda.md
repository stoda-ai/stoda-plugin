Stoda-wide defaults (ADR-035 Decision 12). Every skill and script reads these: there are no client profiles (ADR-035
Story 5). They name no client. Change a value here and nowhere else.

`admin_contact` and `support_channel` are who the skills send people to ("ask <admin_contact> in <support_channel>").
`app_folder_parent` is the folder that holds the builder's apps. `mac_runtime` is the runtime `setup` installs on a
Mac when neither OrbStack nor Docker Desktop is there; a Mac that has either uses it. Under WSL the runtime is always
Docker Desktop. `template_repo` is the shared template every app is made from: no app saves into it.

| Key | Value |
|---|---|
| admin_contact | the Stoda team |
| support_channel | your Stoda channel on Slack |
| app_folder_parent | ~/Stoda |
| mac_runtime | docker-desktop |
| template_repo | stoda-templates/nextjs-app |
