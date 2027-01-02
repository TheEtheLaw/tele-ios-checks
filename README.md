# Tele for iPhone

A remote and keyboard for TVs that run Tele, a home screen app for TVs: what's on (and where it is, to be moved), the keys, what
to watch, links and words from any app's Share sheet, and the iPhone's screen on the TV. It pairs with the codes the TV shows, works
only on the home Wi-Fi, and collects nothing.

- `App/`: the app. `Share/`: the Share sheet's part. `Show/`: the part that gets the iPhone's screen from iOS and sends it to the TV.
  `Core/`: what they all use (`Core/Plain` is plain Swift, `Core/Apple` uses Apple's frameworks).
- `Core/Plain/Wire.swift`, `TvCall.swift`: the link. What's asked and answered is encrypted (from build 11 on; a TV app from before 4.82 still gets
  it signed only, until it has taken an encrypted one: `Tv.sealed`).
- `Tests/`, `UITests/`: the tests; `standin/`: the TV they talk to, with the TV app's own end of the link (Java).
- `ci/`: what GitHub's Macs run. The code comes up as `update.tgz`, which they unpack.
