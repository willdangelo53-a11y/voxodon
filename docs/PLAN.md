# Voxodon plan

A Mastodon app for blind and low-vision people, built for everyone. Created by William D'angelo
(Furball); its Mastodon code started life in Monodon, the author's black-and-white client.

The idea: **a friend reading your timeline to you.** Each post is a card that's narrated in a
warm, natural voice ("Alper posted this a couple of hours ago. … There's a photo here. It's an
old Palm handheld in someone's hand.") rather than a list of labels ("Image 1. Button.").
Personality is what softens VoiceOver's limits.

## Goals

For people with limited or no vision, everything else serves these six:

1. **Easy to sign in**
2. **Easy to post**
3. **Easy to read**
4. **Easy to reply**
5. **Easy to favourite, boost and bookmark**
6. **Easy to navigate**

Each one should work by sound and touch alone, without needing to find anything on screen,
and every feature below is checked against them before it ships.

## Decisions so far

- **Its own app and repository**, with its own copy of the Mastodon code (`Voxodon/Mastodon`).
- **VoiceOver first.** The app is built to be used with VoiceOver on, speaking through the
  user's own VoiceOver voice and rate. Its **own speaker** (for people who don't use VoiceOver,
  or want hands-free listening) comes second, with natural voices.
- **Two levels of detail**, switchable at any time:
  - **Simple:** streamlined. First names, short times, the essentials of media and links,
    trailing hashtags summed up.
  - **Detailed:** full handles ("alper at mas.to"), visibility, edits, every hashtag, link
    titles and summaries, all counts, your own likes and boosts.
- **Sound is essential.** Clear, short, focused sounds lead the user: what kind of thing is
  coming, where they are, and whether an action worked.

## Narration

A pure step turns a post into a script of lines; each line can carry a sound cue. It's testable
without any screen (`Voxodon/Narration/Narrator.swift`, checked by `check narrate`).

| Part | Simple | Detailed |
| --- | --- | --- |
| Who | "Alper posted this an hour ago." | "Alper, that's alper at mas.to, posted this an hour ago." |
| Boost | "Henry shared a post from Alper." | same, plus Alper's handle and time |
| Reply | "Iris replied to Alper." | "Iris, that's iris at neuromatch.social, replied to Alper and Bonkers." |
| Content warning | "Heads up, there's a content warning: spoilers." | same |
| Text | leading @mentions dropped (the intro already says who); hashtags read as words; links never read as raw addresses; custom emoji dropped | custom emoji read by name; all hashtags |
| Photos | "There's a photo here. It's a dog asleep on a couch." | plus who wrote the description |
| No alt text | "There's no description, but it looks like a cat on a windowsill." (on-device) | same |
| Links | "There's a link to nytimes.com." | "…an article on nytimes.com called 'Title'. It says: summary." |
| Poll | "There's a poll: tea, or coffee. It closes in 2 days." | plus results once voted or closed |
| Counts | "4 replies and 16 likes." | "4 replies, 2 boosts and 16 likes. You liked it." |

Wording varies a little from post to post so it doesn't sound canned, but the same post always
reads the same way. Generated descriptions always say so ("it looks like"), because they can
be wrong.

**Status:** built and checked (`check narrate`: 38 checks, plus real #askfedi posts from
mastodon.social). Known gaps: hashtags that some non-Mastodon servers send as plain text
("#KeePassXC") are read as written; custom emoji are dropped in simple mode, which can leave
a gap where someone used one as a word.

## Gestures (VoiceOver on)

| Gesture | Action |
| --- | --- |
| Swipe up / down | Next / previous post (the card is an "adjustable" element) |
| Double tap | Like, or unlike. Spoken and sounded, so a mistake is heard and easily undone |
| Double tap and hold | Reply by voice |
| Two-finger double tap (magic tap) | Pause / resume reading |
| Two-finger scrub (escape) | Back |
| Actions rotor | Boost, bookmark, open thread, open profile, open link, hear media again, show content warning |

With the app's own speaker (VoiceOver off), the same gestures are handled directly.

**Menu bar:** Home, Notifications (with an unread count), Compose, Search, Me, Settings. With
VoiceOver it's the element right after the card, so one swipe right from any post reaches it;
swipe up/down moves through the menu (each item with its own sound), double tap opens. With the
app's own speaker, a two-finger swipe opens it as a spoken menu with the same controls. The
exact gesture is checked against VoiceOver's reserved ones before it's final.

## Image descriptions

0. Voices stay on the device too: Apple's Premium and Enhanced voices, and Personal Voice
   (next). No cloud voices such as ElevenLabs, by decision.
1. Alt text, always first.
2. Otherwise on device: Vision (text in the image, objects, scenes, people and animals), then
   Apple's on-device language model to turn those into one natural sentence where available;
   a plain sentence from the Vision results otherwise. Nothing leaves the phone.
3. Cached per image.

## Voice replies

Hold, a pulse and a sound for "listening", speak, on-device transcription, then the draft is
read back with who it goes to and its visibility, and **only sent after an explicit confirm.**
Re-record and cancel are always one gesture away.

## Signing in and joining

Mastodon's usual sign-in sends you to your server's web page, which the app doesn't control.
Voxodon keeps as much of it native and spoken as it can:

- **A spoken welcome** that asks one thing at a time: "Do you already have a Mastodon account?"
- **Finding your server:** type or dictate it ("mastodon.social", "@me@mas.to", a profile
  link: all are understood). It's checked as you go and read back ("Found mas.to, about 180,000
  people"). Spelling help on request.
- **No account yet:** a short list of open, general-purpose servers (from joinmastodon.org),
  each read with its size, language and what it's about, and **a native sign-up form**
  (Mastodon's API supports creating an account in the app: username, email, password, the
  server's rules read aloud, agreement). Only the email confirmation happens outside the app.
- **Before the web page opens,** it says what's coming: "Your server's sign-in page opens next.
  It has an email field, a password field and a Log in button. Your password manager can fill
  them in. Two-factor codes go in on the page after." Coming back, it confirms: "You're signed
  in as Will on mas.to."
- **Every step is announced and sounded,** errors are spoken plainly with what to do next, and
  nothing times out while someone is typing or listening.
- Tested on the common servers' sign-in pages with VoiceOver, including two-factor.

## Sounds

Short (well under a quarter second), distinct and never cluttered. They mix with VoiceOver's
speech rather than interrupting it.

- **Kind:** new post, boost, reply, content warning, photo, link, poll.
- **Place:** top and end of the timeline (a soft bump), new posts arrived, loading.
- **Result:** liked, unliked, boosted, sent, failed.
- On by default, with a volume setting and an off switch.

## Also needed

- Read-all mode that moves on by itself, and "where am I" (post 3 of 20, which screen).
- Notifications, threads, profiles, and search (including spoken search) narrated the same way.
- Spoken loading and error states; nothing happens silently.
- Speaker settings: voice, rate, detail level. VoiceOver mode follows the user's VoiceOver
  settings.
- A spoken first-run tutorial; accessible sign-in (any Mastodon server).
- For release: other languages, privacy policy, App Store accessibility details, and testing
  with blind and low-vision people before launch.

## Build order

1. ✅ **Narrator**: the script for every kind of post and notification, both detail levels, tested.
2. ✅ **App target** sharing the Mastodon code; spoken sign-in; the three zones (post, actions,
   menu) with the VoiceOver gestures and the same gestures without VoiceOver; auto mode;
   compose and reply with read-back and confirm; notifications, threads, profiles; settings.
   Checked in the Simulator without VoiceOver (the Simulator can't run VoiceOver); VoiceOver
   needs a real iPhone.
3. ✅ **Sounds** (first set, generated on device; to be tuned by ear on a phone).
4. ✅ **Image descriptions** on device: Apple Intelligence looks at the photo itself (iOS 27,
   phones whose model supports vision); otherwise Apple Intelligence phrases what Vision found,
   guarded so it can't invent things Vision didn't see; otherwise a plain phrase from Vision.
   Checked on real photos on a Mac (`check describe`). Vision can't run in the Simulator.
5. ✅ **Voice replies**: hold, speak, hear it back, then Send (whose label says exactly what goes
   to whom), say it again, edit as text, or cancel. Needs a real iPhone to try.
   Also ✅ **Search** (people, hashtags, posts) and hashtag timelines.
6. ✅ **Voices and languages**: best installed voice first, a voice picker, per-part tone,
   pronunciations, sentence-by-sentence follow-along, posts in other languages read in their
   own voice or translated on device.
7. **Own speaker** mode with natural voices and read-all.
7. Notifications, threads, profiles, search; tutorial; testing with users.


## App Store readiness

- ✅ Mute, block and report (App Review guideline 1.2), each confirmed.
- ✅ Privacy manifest (no tracking, no data collected); export compliance.
- ✅ Reduce Motion, Larger Text (accessibility sizes), Voice Control names and actions,
  keyboard and braille display keys, gesture hints setting.
- ✅ Spoken first-run practice.
- ✅ Public pages: https://willdangelo53-a11y.github.io/voxodon/ (privacy, support, accessibility).
- ✅ Listing text, accessibility labels and review notes: `AppStore/LISTING.md`.
- ✅ Screenshots (6.9") and a 30-second App Preview with sound.
- To do on a phone before submitting: test every accessibility label claim with VoiceOver,
  Voice Control and the largest text; TestFlight with blind and low-vision testers.
