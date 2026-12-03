# App Store listing

Everything to paste into App Store Connect, with character counts where Apple sets a limit.

## Names

- **App name** (30): `Voxodon` 
- **Subtitle** (30): `Mastodon, read aloud for you` (28)
- **Primary category:** Social Networking. **Secondary:** Utilities.
- **Age rating:** answer the questionnaire honestly; a Mastodon app showing unfiltered posts is
  usually rated 17+ (user-generated content, unrestricted web access via links).

## Promotional text (170, can change any time)

```
Built for blind and low-vision people: every Mastodon post read aloud like a friend would, with clear sounds, simple gestures, and photos described on your iPhone.
```
(166)

## Description (4,000)

```
Voxodon is a Mastodon app made for blind and low-vision people. Every post is read to you the way a friend would read it: who wrote it and when, what they said, what the photo shows, where the link goes, and how people reacted. Short, clear sounds tell you what's coming, and a few simple gestures do everything.

MADE FOR VOICEOVER
• Each screen has three parts: the post, its actions, and the menu. Swipe up and down to move, swipe right and left between parts, double tap to act.
• Double tap to like. Double tap and hold to reply by voice.
• Two-finger double tap for auto reading: post after post, hands free.
• Works with VoiceOver's own voice and speed, and just as well without VoiceOver, in the most natural voice on your iPhone.
• Voice Control, Larger Text, Reduce Motion, keyboards and braille displays supported.

READ LIKE A PERSON, NOT A ROBOT
• "Maya posted this an hour ago. There's a photo here. It's a wooden bench in the sun, with a ginger cat curled up on one end."
• Long posts are read sentence by sentence, with the sentence highlighted on screen so you can follow along.
• Each part of a post has its own tone: the post itself clear and even, photos and links like an aside, the counts quick and soft.
• Choose simple reading, or detailed with full usernames, every hashtag, and link summaries.

PHOTOS, DESCRIBED
• The poster's own description always comes first.
• When there isn't one, Voxodon describes the photo on your iPhone with Apple Intelligence, and always tells you it's a guess.

ANY LANGUAGE
• Voxodon tells you which language a post is in, then reads it in a voice for that language, or translates it on your iPhone.

EVERYTHING YOU NEED
• Reply by voice: speak, hear it back, then send. Nothing is sent until you confirm.
• Write posts, like, boost, bookmark, search, notifications, threads and profiles.
• Mute, block and report, each confirmed first.
• A one-minute spoken practice teaches every gesture when you start.

PRIVATE BY DESIGN
Voxodon collects no data. Reading, photo descriptions, translation and speech recognition all happen on your iPhone. It talks only to your own Mastodon server.

Works with any Mastodon server. Created by William D'angelo (Furball).
```

## Keywords (100, comma-separated, no spaces needed)

```
blind,VoiceOver,screen reader,low vision,accessibility,fediverse,audio,read aloud,talking,braille
```
(98) "Mastodon" and "Voxodon" are already searchable from the name and subtitle.

## URLs

- **Support URL:** https://willdangelo53-a11y.github.io/voxodon/support
- **Marketing URL:** https://willdangelo53-a11y.github.io/voxodon/
- **Privacy policy URL:** https://willdangelo53-a11y.github.io/voxodon/privacy

## App Privacy ("nutrition label")

Choose **"Data Not Collected"**. Voxodon doesn't collect data: everything is on the device or
between the person and their own Mastodon server (which Apple doesn't count as the developer
collecting it).

## Accessibility Nutrition Labels

Declare support only where it holds for the app's common tasks (reading, posting, replying,
liking, navigating). Based on the current build:

| Feature | Answer | Why |
| --- | --- | --- |
| VoiceOver | **Yes** | Built for it; every task works by VoiceOver gestures |
| Voice Control | **Yes** | Named zones and actions ("Next post", "Like"); confirm on a phone |
| Larger Text | **Yes** | Scales to the largest accessibility sizes; panels wrap |
| Dark Interface | **Yes** | Light and dark, both high contrast |
| Differentiate Without Color Alone | **Yes** | Nothing relies on color |
| Sufficient Contrast | **Yes** | Near-black and white throughout |
| Reduced Motion | **Yes** | Scrolling and highlights don't animate with Reduce Motion |
| Captions | **No (not applicable)** | Voxodon doesn't play video or audio |
| Audio Descriptions | **No (not applicable)** | Voxodon doesn't play video |

Test each "Yes" on a real iPhone before submitting (see the checklist in `docs/PLAN.md`).

## App Review notes

```
Voxodon is a Mastodon client designed for blind and low-vision users. To review without an account, any public Mastodon server works; for example sign in at mastodon.social with a test account.

Gestures: swipe up/down to move between posts; swipe right for a post's actions and then the menu; double tap to act. With VoiceOver off, the same gestures work anywhere on the screen.

User-generated content: every post, notification and profile offers Mute, Block and Report in its actions (swipe right from a post, then swipe up). Reports go to the server's moderators. Users choose which server they join, and each server publishes its own rules.

The microphone and speech recognition are used only when the user chooses to reply by voice.
```

## Header and Search Results (optional)

The **Header and Search Results** tab takes one custom header: `AppStore/header/` has it at both
supported sizes (5244 x 2950 and 3840 x 1646), no transparency. Under **Search Results**, upload
`AppStore/search/search-3840x2560.png` (or the 1920 x 1280 one): the icon, name and four
points beside a real app screen. Screenshots and the preview go
in the next tab, **App Previews and Screenshots**, not here.

## Screenshots

`AppStore/screenshots/6.1-inch/` (1206 x 2622, the required size) and `AppStore/screenshots/6.9-inch/` (1320 x 2868), no transparency, in this order:

1. Every post, read like a friend would
2. Follow along, sentence by sentence
3. Like, boost, reply. One swipe away
4. Posts in any language
5. Learn it in a minute

Made with made-up people and posts (`Tools/Screenshots/sample_server.py`), framed by
`Tools/AppStore/frame.swift`.

## App Preview (video)

`AppStore/preview/voxodon-preview.mov`: 30 seconds of Voxodon reading posts aloud, with its
sounds, so someone browsing the store can hear exactly what it is. Upload as the first preview.


## In-app purchases (version 1.1)

Tip jar, three **consumable** in-app purchases. Create them in App Store Connect under
**Monetization**, **In-App Purchases** (needs the Paid Apps agreement, banking and tax set up),
then add them to the 1.1 version before submitting.

| Reference name | Product ID | Price | Display name | Description |
| --- | --- | --- | --- | --- |
| Small tip | `io.github.willdangelo53a11y.voxodon.tip.small` | $0.99 | Small tip | A small thank-you |
| Medium tip | `io.github.willdangelo53a11y.voxodon.tip.medium` | $2.99 | Medium tip | A generous thank-you |
| Large tip | `io.github.willdangelo53a11y.voxodon.tip.large` | $4.99 | Large tip | A very generous thank-you |

Product IDs can't contain hyphens, so these spell the account name without one. Each needs a
review screenshot: the Support Voxodon screen.

**What's New in 1.1** (for the version's release notes):

```
Support Voxodon: an optional tip jar, in the menu and in Settings. Voxodon stays free and nothing is locked; a tip just says thank you.
```
