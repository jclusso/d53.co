![image](public/meta-image.png)

D53 is a web based DNS lookup tool built on Ruby on Rails.
Its purpose is to offer a user friendly version of the `dig`
command, but with an intuitive and visually pleasing interface.

**Key Features**
- Remembers the last record type you queried.
- Keeps a log of your recent queries in the browser session.
- Allows you to query from a list of top DNS providers.
- Can ask the domain's own nameservers instead, and shows each step from the root to them.
- Shows a domain's common records on one page, also at `/all/example.com`.
- Compares the answers of every DNS provider, also at `/compare/a/example.com`.
- Has PWA support so you can install on mobile and have a semi-native experience.
- Answers `curl https://d53.co/mx/google.com` in plain text or JSON. See [the API](https://d53.co/api).
