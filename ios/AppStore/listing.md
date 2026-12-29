# Huske for iPhone: App Store listing

The single source for the App Store product page and the App Review notes.
Each release's `submit` job writes the description, promotional text, keywords
and What's New from here (`ios/scripts/submit-app-store.py`), so change them
here: an edit made in App Store Connect is overwritten. A version with its own
iPhone notes gets a `## What's New (4000): X.Y.Z` section; without one it says
it is in step with that Huske for Mac release. Limits are App Store Connect's. Never put review contact details (phone, email) in this
file: the repository is public.

Plan and reasoning: [`docs/research/app-store-distribution.md`](../../docs/research/app-store-distribution.md).

## App information

| Field | Value |
|---|---|
| Name (30) | Huske for iPhone ("Huske" is taken; the home screen still says Huske) |
| Subtitle (30) | Record here, transcribe on Mac |
| Bundle ID | `cloud.tiagomoraes.huske.ios` |
| SKU | `huske-ios` |
| Apple ID | 6838172707 (https://apps.apple.com/app/id6838172707) |
| Primary language | English (U.S.) |
| Primary category | Productivity |
| Secondary category | Utilities |
| Content rights | No third-party content |
| Age rating | 4+ (every questionnaire answer is "None" or "No") |
| Price | Free |
| Availability | All storefronts except China mainland (which requires an ICP filing and AIGC/security declarations). Off for Apple silicon Macs and Apple Vision Pro. |
| Copyright | 2026 Tiago Moraes |
| Support URL | https://huske.tiagomoraes.cloud/support/ |
| Marketing URL | https://huske.tiagomoraes.cloud/ |
| Privacy Policy URL | https://huske.tiagomoraes.cloud/privacy/ |

The support and privacy pages must be live on the site before the first
submission (guideline 2.1(a): "fully functional URLs").

## App Privacy

**Data Not Collected.** Recordings go peer to peer to the user's own Mac,
never to the developer. There are no analytics, crash-reporting SDKs or
servers. Apple's definition of "collect" is data the developer or its
partners can access off the device. Revisit this if that ever changes.

## Promotional text (170)

Record on your iPhone, and your own Mac transcribes it and sends the words back. No cloud, no account.

## Description (4000)

Huske is a voice recorder whose recordings go straight to your own Mac, where Huske transcribes them. There's no cloud and no account. The transcript comes back to your iPhone when the Mac is done.

Record anywhere
• Keeps recording with the screen locked. A Live Activity on the Lock Screen and in the Dynamic Island shows the time, with Pause and Stop.
• Start and stop from the Action button or Control Center without opening the app.
• Siri and Shortcuts can start, pause and stop a recording, and get your latest transcript.
• Play back and share recordings, and copy or share transcripts.
• Search titles and everything that was said.

Transcribed on your Mac
• Pair once with the QR code that Huske for Mac shows. Huske for Mac is free at huske.tiagomoraes.cloud.
• Recordings travel over your Wi‑Fi, or directly between the two devices when the phone isn't on a network. They're encrypted with a key that only your two devices hold.
• Your Mac transcribes on the device, and the text appears on the phone, ready to copy.

Private by design
• No account, no analytics, no tracking. Nothing goes to a server.
• Open source under the MIT license.

Huske for iPhone needs iOS 18 or later. Transcription needs Huske running on a Mac with Apple silicon and macOS 14 or later.

Let people know before you record them.

## What's New (4000): 0.19.0

A new look, quieter and at home on your iPhone.

• A redesigned app: your recordings in a clean list grouped by day, with what was said right under each title.
• Search titles and everything that was said.
• The recorder folds into a small bar while you browse, and opens back up with a tap.
• A new Live Activity, Dynamic Island and app icon.

## Keywords (100 bytes)

transcribe,transcription,recorder,voice notes,meeting,dictation,mac,offline,private,audio,notes

## Screenshots and creative asset

Designed panels, not bare captures. They follow DESIGN.md: neutral canvas and
ink, SF Pro for our words, New York only for what someone said, red only for
recording. The phone screens come from the app's demo mode, so every
conversation is made up and no real Mac name appears.

    ios/AppStore/art/capture.sh   # simulator captures → art/captures/
    ios/AppStore/art/render.sh    # → art/out/universal.jpg, 69-1…5.jpg, 63-1…5.jpg

| # | Panel | Phone screen |
|---|---|---|
| 1 | A recorder for the places your Mac isn’t. (*huske* wordmark) | recording |
| 2 | “Okay, quick idea before I forget it.” (the spoken line, in serif) | transcript |
| 3 | Keeps recording with the screen locked. (ink panel) | Lock Screen Live Activity |
| 4 | Straight to your Mac. No cloud, no account. | Mac screen |
| 5 | Every recording, and where it is. (close-up of the sync states) | library |

- **Sizes.** App Store Connect requires the 6.3" set, "iPhone with Dynamic
  Island (medium display)", 1206×2622. Larger and smaller iPhones scale from
  it, and the 6.9" set (1320×2868) is optional.
- **Universal asset.** `universal.jpg` (5244×2950) is the product page header
  and the search results card: "Record on your iPhone. Your Mac writes it
  down." beside two phones. Everything sits in the central safe area.
- **No URLs or prices.** Apple's asset guidance forbids them in any art.

Promotion beyond the store page: [`launch.md`](launch.md).

## App Review notes (4000 bytes)

> Huske for iPhone is a voice recorder. Each recording is sent directly, over the local network or peer to peer, to the user's own Mac running Huske for Mac. Huske for Mac is free and open source, and is a signed and notarized download at https://huske.tiagomoraes.cloud. The Mac transcribes the recording on the device and sends the transcript back to the phone.
>
> Testing without a Mac: everything on the phone works on its own. That covers recording (also with the screen locked, with a Live Activity and Pause/Stop), the "Huske Record" control for the Action button and Control Center, Siri and Shortcuts actions, playback and sharing. Without a paired Mac, recordings wait as "Waiting for Mac".
>
> Pairing and transcription need a Mac. The attached 46-second screen recording shows the whole round trip: Huske for Mac makes a pairing code, Huske for iPhone opens it and pairs, records, and the recording travels to the Mac, is transcribed there and comes back to the phone. In that recording the iPhone app runs in the iOS Simulator on the same Mac; a video filmed on a physical iPhone can be provided on request. A pairing code is created by the Mac app and works once, for ten minutes, so a static sample code can't be provided. To pair yourself, install Huske for Mac on a Mac with Apple silicon (macOS 14+), open its iPhone pane and choose Pair iPhone.
>
> Permissions:
> - Microphone: to record.
> - Camera: only to scan the pairing QR code that the Mac app shows.
> - Local Network: to find the paired Mac over Bonjour (`_huske-sync._tcp`) and send recordings to it directly.
>
> Background modes:
> - audio: keeps an active recording going while the phone is locked (AVAudioSession record).
> - fetch and processing: finish sending completed recordings to the paired Mac.
>
> The Live Activity shows the recording in progress, as AudioRecordingIntent requires for recordings started from the Action button.
>
> There are no accounts, no servers and no data collection. Encryption is only Apple's: Network.framework TLS with a pre-shared key, and CryptoKit.

## Review video (attach in App Review Information)

**Attached now:** a 46-second screen recording, side by side with captions.
- **Mac side:** a separate Huske for Mac instance with a temporary home, so
  none of the owner's transcripts or devices appear, captured by window ID
  only.
- **iPhone side:** the iOS Simulator, with a real pairing, recording, sync and
  transcription.
- **The speech:** a synthetic voice played through the MacBook speakers.

App Review asks apps with required hardware for "a video (not a screen
recording)" on a physical device. If they ask for one, film this on a
physical iPhone and Mac. Use no real recordings, Mac names or people, and keep
it about two minutes:

1. Huske for Mac open on the iPhone pane: choose Pair iPhone, and the QR code appears.
2. The iPhone camera scans it, Huske opens, and Pair is pressed. Both apps show the pairing.
3. Record about 20 seconds of speech. Lock the phone and show the Live Activity. Stop from it.
4. Unlock: the recording shows Sending, then Transcribing.
5. On the Mac the transcript appears. On the phone the transcript arrives and Copy works.
6. The Action button (or Control Center) starts and stops a recording without opening the app.
