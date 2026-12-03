# Voxodon

**Mastodon, read to you like a friend would.**

Voxodon is a Mastodon app for iPhone, made for blind and low-vision people. Every post is
narrated in a warm, natural way ("Alper posted this an hour ago … There's a photo here. It's
an old Palm handheld in someone's hand.") rather than as a list of labels, and short, clear
sounds tell you what's coming and whether things worked.

<p>
  <img src="docs/screenshots/voxodon-post-dark.png" width="300" alt="Voxodon in dark mode. Large text reads: Maya Chen wrote this an hour ago. Finally finished the garden bench I've been building all spring. Then: There's a photo here. It's a wooden garden bench in afternoon sun, with a ginger cat curled up on one end. It links to a page on Maya's Workshop: How I built a bench with no screws. 12 replies and 64 likes. Below are the Actions and Menu zones.">
  <img src="docs/screenshots/voxodon-actions-light.png" width="300" alt="Voxodon in light mode. Here's one from Theo Okafor, 2 hours ago. Quick poll for the fediverse: what's your go-to sound while reading? There's a poll: Rain, Coffee shop, or Silence. It closes in 24 hours. The Actions zone is selected, showing Like, 3 of 8.">
</p>

*The screen shows what Voxodon says, in large, high-contrast text. The people and posts in these screenshots are made up.*

Created by **William D'angelo (Furball)**, who owns the copyright.
Free to use, change and share for any **noncommercial** purpose; see [License](#license).

## Goals

Everything serves six things, by sound and touch alone:

1. Easy to sign in
2. Easy to post
3. Easy to read
4. Easy to reply
5. Easy to favourite, boost and bookmark
6. Easy to navigate

## How it works

Each screen has three zones, top to bottom: **the post**, **its actions**, and **the menu**.

| Gesture (VoiceOver on) | What it does |
| --- | --- |
| Swipe up / down | Next / previous post (or action, or menu item) |
| Swipe right / left | Post → actions → menu, and back |
| Double tap | Like the post, or do the chosen action or menu item |
| Double tap and hold | Reply by voice: speak, hear it back, then send |
| Two-finger double tap | Auto reading on or off: post after post, hands free |
| Two-finger scrub | Back |

With VoiceOver off, the same gestures work anywhere on the screen, a single tap repeats
what's chosen, and Voxodon speaks for itself with the most natural voice on the phone.

- **Natural voices:** Voxodon picks the best voice on the phone (Premium, then Enhanced),
  lets you choose any installed voice in Settings (or your Personal Voice, if you've made
  one), and gives each part of a post its own tone: who posted it brisk, the post itself
  even, photos and links a little lower like an aside, the counts quick and soft.
- **Follow along:** long posts are read sentence by sentence, and the sentence being read is
  highlighted and kept in view, so the text moves with the voice.
- **Other languages:** Voxodon says which language a post is in, then reads it in a voice for
  that language, or translates it on the phone with Apple's Translation, as you choose.
- **Two reading styles:** simple (first names, the essentials) and detailed (full
  usernames, who can see each post, every hashtag, link summaries, all the counts).
- **Photos:** the poster's description first. Without one, Voxodon describes the photo on
  the phone: Apple Intelligence looks at the image itself where the phone supports it,
  otherwise Apple's Vision framework finds what's in it. A made-up description is always
  introduced as a guess ("it looks like…").
- **Links** say where they go and what the page is called; web addresses are never read out.
- **Replies** start with the people being answered, so they're notified; nothing is sent
  without hearing it back first.
- **Search**, notifications, threads and profiles all read the same way.
- **Sounds** are generated on the phone and mix with VoiceOver and music.
- **Mute, block and report** from any post, notification or profile, each confirmed first.
- **Learn it in a minute:** a spoken practice with pretend posts teaches every gesture on
  first sign-in, and can be repeated from Settings.
- **More ways in:** Voice Control (named zones and actions such as "Next post"), keyboards
  and braille displays (arrows, Space or Return, R, A, Escape), Larger Text up to the
  largest sizes, Reduce Motion, and gesture hints you can turn off.
- **Tip jar:** optional tips through Apple's in-app purchase. Voxodon is free and nothing is
  locked; a tip just says thank you.

See [CHANGELOG.md](CHANGELOG.md) for what's new in each version.

## Privacy

Everything Voxodon does with your posts happens on your iPhone: reading, photo descriptions
(Apple's on-device models), and speech recognition where the phone supports it. It talks only
to your own Mastodon server (and, if you set up push notifications, to a relay you run
yourself, which can't read them). No analytics, no tracking, no other servers.

## Push notifications (optional, bring your own relay)

The standard build has no push notifications. The framework is included for anyone who wants
them: Mastodon's Web Push, end-to-end encrypted to a key that never leaves the phone, a
notification extension that decrypts on the phone, and a small PHP relay you host yourself.
Build with `project-push.yml` and follow [Relay/DEPLOY.md](Relay/DEPLOY.md). It needs a paid
Apple developer account and your own identifiers; nothing points at anyone else's relay.

## Build

Requires Xcode 27 (iOS 17 or later on the phone; photo descriptions by Apple Intelligence need
iOS 27 on a phone that supports it) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen   # once
xcodegen generate        # makes Voxodon.xcodeproj from project.yml
open Voxodon.xcodeproj
```

To run on your own iPhone, set your team in Xcode (Signing & Capabilities > Team) and change
the bundle identifier in `project.yml` to one of your own. To browse without signing in (debug
builds only), launch with `-demoTag photography`. For screenshots with made-up posts, run
`python3 Tools/Screenshots/sample_server.py` and launch with
`-demoTag sample -demoServer http://127.0.0.1:8098`.

### Checks

The narration and photo description can be checked on a Mac, no phone needed:

```bash
swiftc -O -o check Tools/Check/*.swift Voxodon/Narration/*.swift Voxodon/Mastodon/Mastodon.swift \
  Voxodon/Mastodon/MastodonClient.swift Voxodon/Mastodon/HTMLText.swift Voxodon/Mastodon/Route.swift
./check narrate
```

## Layout

- `Voxodon/App`: the screens, gestures, speech, sounds, voice input
- `Voxodon/Narration`: what's said for each post and notification, and photo descriptions
- `Voxodon/Mastodon`: the Mastodon client, models and sign-in
- `Voxodon/Push`, `VoxodonPush`, `Relay`: optional push notifications (see above)
- `Tools/Check`: Mac checks for the narration
- `docs/PLAN.md`: the design plan and decisions
- `docs/RELEASE.md`: how to release on the App Store; `AppStore/`: the listing, screenshots and preview

## License

Voxodon is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE.md).

In plain words (the license itself is what counts):

- **You can** use, study, change and share Voxodon, and make your own versions of it, for any
  noncommercial purpose. Individuals, schools, charities, public bodies and community groups
  are welcome.
- **You must** keep the copyright notice and license with every copy, changed or not, so
  William D'angelo (Furball) stays credited as the creator.
- **You can't** sell Voxodon or a version of it, or use it in a product or service people pay
  for, without written permission from the copyright holder. Ask through GitHub if you'd like
  to discuss that.

This is a "source-available" license rather than an OSI "open source" one, because it doesn't
allow commercial use.

## Credits

- Created by William D'angelo (Furball).
- [Atkinson Hyperlegible Next](https://www.brailleinstitute.org/freefont/) by the Braille
  Institute, under the SIL Open Font License (`Voxodon/Resources/Fonts/OFL.txt`).
- Built for [Mastodon](https://joinmastodon.org) and the fediverse.

See [NOTICE](NOTICE) and [CONTRIBUTING.md](CONTRIBUTING.md).
