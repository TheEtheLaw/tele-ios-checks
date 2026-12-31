# Tele for iPhone

A remote and keyboard for TVs that run Tele, a home screen app for TVs: what's on (and where it is, to be moved), the keys, what
to watch, and links and words from any app's Share sheet. It pairs with the codes the TV shows, works only on the home Wi-Fi, and
collects nothing.

- `App/`: the app. `Share/`: the Share sheet's part. `Core/`: what both use (`Core/Plain` is plain Swift, `Core/Apple` uses
  Apple's frameworks).
- `Tests/`, `UITests/`: the tests; `standin/`: the TV they talk to, with the TV app's own end of the link (Java).
- `ci/`: what GitHub's Macs run. The code comes up as `update.tgz`, which they unpack.
