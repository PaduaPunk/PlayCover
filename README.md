<div id="top"></div>

‎<h1 align="center">[![Contributors][contributors-shield]][contributors-url]
[![Forks][forks-shield]][forks-url]
[![Stargazers][stars-shield]][stars-url]
[![Issues][issues-shield]][issues-url]
[![GPLv3 License][license-shield]][license-url]
[![Weblate](https://img.shields.io/weblate/progress/playcover?style=for-the-badge)](https://hosted.weblate.org/projects/playcover/playcover/)
</h1>



<!-- PROJECT LOGO -->
<br />
<div align="center">
  <a href="https://github.com/PlayCover/PlayCover">
    <img src="images/logo.png" alt="Logo" width="80" height="80">
  </a>

  <h3 align="center">PlayCover</h3>

  <p align="center">
    Run iOS apps and games on Apple Silicon Macs with mouse, keyboard and controller support.
    <br />
    <br />
    <a href="https://playcover.github.io/PlayBook">Documentation</a>
    ·
    <a href="https://discord.gg/RNCHsQHr3S">Discord</a>
    ·
    <a href="https://playcover.io/">Website</a>
  </p>
</div>

<!-- ABOUT THE PROJECT -->
## About The Project

Welcome to PlayCover! This software is all about allowing you to run iOS apps and games on Apple Silicon devices running macOS 12.0 or newer.

PlayCover works by putting applications through a wrapper which imitates an iPad. This allows the apps to run natively and perform very well.

PlayCover also allows you to map custom touch controls to keyboard, which is not possible in alternative sideloading methods such as Sideloadly. 

These controls include all the essentials, from WASD, camera movement, left and right clicks, and individual keymapping, similar to a popular Android emulator’s keymapping system called Bluestacks.

This software was originally designed to run Genshin Impact on your Apple Silicon device, but it can now run a wide range of applications. Unfortunately, not all games are supported, and some may have bugs.

Localisations handled in [Weblate](https://hosted.weblate.org/projects/playcover/).

![Fancy logo](./images/dark.png#gh-dark-mode-only)
![Fancy logo](./images/light.png#gh-light-mode-only)

<p align="right"><a href="#top">⬆️ Back to top️</a></p>

<!-- GETTING STARTED -->
## Getting Started

Follow the instructions below to get Genshin Impact, and many other games, up and running in no time.

### Prerequisites

At the moment, PlayCover can only run on Apple Silicon Macs. This means that only devices with M-series SoCs (eg. M1) are supported.

If you have an Intel Mac, you can explore alternatives like Bootcamp or emulators.

### Download

You can download stable releases [here](https://github.com/PlayCover/PlayCover/releases), or build from source by following the instructions in the Documentation.

### Documentation

To learn how to setup and use PlayCover, visit the documentation [here](https://playcover.github.io/PlayBook).

### Homebrew Cask
We host a [Homebrew](https://brew.sh) tap with the [PlayCover cask](https://github.com/PlayCover/homebrew-playcover/blob/master/Casks/playcover-community.rb). To install from it run:

```sh
brew install --cask PlayCover/playcover/playcover-community
```

To uninstall:
1. Remove PlayCover using `brew uninstall --cask playcover-community`;
2. Untap `PlayCover/playcover` with `brew untap PlayCover/playcover`.

### Clapper with Duet Display

This build includes a compatibility library for `com.newsclapper.video`. Duet's
second display can make UIKit report that the screen is being captured. Inside
Clapper, the library reports an inactive capture state through both capture
getters and generic integer traits, and suppresses screen capture change
notifications. It also applies during actual screen recording.
Other apps, screenshot notifications, camera recording, and ReplayKit are unchanged.
PlayCover installs and updates the library before signing and launching Clapper.

Clapper uses a 390×844 portrait phone canvas inside a resizable window. Drag a
corner or use **Tamaño → Aumentar tamaño / Reducir tamaño** (⌘+ / ⌘−) to scale
the entire interface proportionally; **Tamaño original** (⌘0) resets it. The internal
canvas stays the same size so cached video and control positions remain aligned;
UIKit scales the interface and its touch coordinates together. The window keeps
its portrait proportions and fits the active display, including Duet. PlayCover
applies this display profile once and preserves subsequent settings changes.
The Live list prepares its phone canvas before creating its cached controls,
so its loading and empty states stay centered when opened in an enlarged window.
The display wrapper disables its decorative text field's own editing and
pointer gestures so buttons receive Catalyst clicks. In the two supported Live
controllers, the same content group moves from that empty field's private text
canvas to the wrapper, where Duet can display it. The media views, child controls
and their order stay intact. The adapter keeps only that empty Live host field's
secure mode off, including when the host's room policy reapplies its recording
restriction after loading. This also covers layouts that cannot move the content
group. Other text fields retain their requested secure modes. Reusing the wrapper
outside Live restores the field's latest requested mode, its original content
parent and supported layout constraints.
`Compatibility/test-live-input.sh` and `Compatibility/test-live-display-host.sh`
check controller scope, delayed capture restrictions, credential isolation, view
identity, restoration, resize and hit testing.
For reproduction diagnostics, a test app copy can opt in with the Boolean
`PlayCoverCaptureDiagnostics` Info.plist key before signing. The library logs
bounded view metadata, capture state and numeric Live join/check errors while
preserving the original error codes. Version-specific Swift storage is read only
when its class, build, offset and allocation match. A uniform Catalyst superclass
rebase is accepted only when every known anchor agrees; `readable=0` means the
value is unavailable. Run
`Compatibility/test-capture-diagnostics.sh` for layout guards, UBSan checks and
NSError/CFError forwarding coverage. The diagnostic timer and error hooks stay
disabled when the key is absent or false.
The same flag enables SDK call and callback metadata, including anonymous recent
room-entry comparisons. Identifiers are compared only in memory and expire after
five seconds; they are never logged. `Compatibility/test-sdk-video-diagnostics.sh`
checks argument forwarding, callback signatures and comparison bounds. The
separate `PlayCoverSDKLogDiagnostics` Boolean enables a bounded SDK log classifier
that emits only predefined flags and the verified numeric kick-code field. It
does not print SDK messages, modules, participant identifiers or credentials.
`Compatibility/test-sdk-log-diagnostics.sh` checks its parser, delegate forwarding,
bootstrap, scope and bounded emission under UBSan.
For client session investigation, `PlayCoverLiveSessionDiagnostics` additionally
observes the app's normal join and join-check responses, including the verified
`/api` base prefix. It logs only HTTP status, numeric business/error codes and
response format. It never issues requests, changes sessions or inspects request
bodies. `Compatibility/test-live-diagnostics.sh` covers endpoint scope, response
redaction, buffer limits and delegate forwarding under UBSan.
`PlayCoverCaptureAPIDiagnostics` adds passive observations of the verified native
capture callbacks, automatic Live snapshots, the common analytics reporter and
the SDK's capture-related entry points. It extracts only predefined bounded
scalars and fixed event categories. Request summaries classify JSON, form,
stream or opaque bodies and selected capture flags; identifiers, credentials,
arbitrary headers, image data and signed upload URLs are never logged. Opaque
traffic remains opaque. This flag also enables the numeric Live error and SDK
observers without enabling the periodic view-tree scan.
The capture API mode marks the first observed `NSURLSessionTask.resume` before
forwarding it, so a pending response cannot hide the request's dispatch time.
Known routes, other Live routes and the verified analytics route receive fixed
labels. A resume event does not prove that a network packet was sent. The test
suite covers enabled, API-only, disabled, unrelated, wrong-version and wrong-build
modes, including nested resumes and native exception forwarding.
An empty task body is only a property of the observed request snapshot; query
parameters or an upload body supplied separately can still carry data.
The query summary retains only the same small capture-related scalars and a
fixed Live-snapshot category, with a 64 KiB URL limit and at most 128 items.
Other query values remain omitted, including signed credentials and identifiers.
`Compatibility/test-capture-signals.sh` checks both runtime class-name forms,
original-call forwarding and the bounded pre-transport analytics classifier.
On a native secure setter call, the API flag can also observe the verified
Live model's recording-policy, role and RTC-platform scalars plus two pointer
presence flags. Reads require the exact executable UUID, Catalyst platform,
version, classes and validated storage layout; no model is changed. Emissions
are capped at 64 per process. The optional bridge remains absent from standalone
input fixtures and is checked in an optimized integrated fixture. Repeated native
setters still observe a newly joined model when the secure Boolean stays equal;
unchanged layout passes do not add policy reads. Presence flags alone do not
establish that a private/exclusive override is active.
Two independent experimental flags isolate the decorative field's behavior:
`PlayCoverPreserveNativeLiveSecureField` forwards its latest native secure-mode
request, and `PlayCoverKeepNativeLiveCanvas` retains the native content parent.
Both default to false. They leave the incoming room policy and the app's network
requests intact. `Compatibility/test-native-live-canvas.sh` covers the individual
and combined modes, scope and restoration. A successful build or a Live link
rejected before RTC entry does not validate either experiment as a playback fix.
Existing LiteAV `.clog` files can be inspected with
`python3 Compatibility/classify-sdk-logs.py FILE.clog`. The classifier uses raw
DEFLATE in memory, caps compressed/decoded input and emits only validated process
metadata and numeric kick-code counts. It writes no decoded log. Run
`python3 Compatibility/SDKLogClassifierTests.py` for privacy, corruption, boundary
and rotation checks. The format follows
[Tencent's published `.clog` decompressor](https://cloud.tencent.com/document/faq/647/43021).
`PlayCoverEnvironmentDiagnostics` observes the native environment check/report in
this exact app build. It records only check events, bounded `env`/`detected`
scalars and predefined reason categories; it never reads `reason_msg` or changes
the checker or its report. `Compatibility/test-environment-diagnostics.sh` tests
forwarding, privacy and scope in five UBSan modes.
An experimental `PlayCoverMacEnvironmentCompatibility` Boolean opts this exact
Catalyst build into correcting the iOS jailbreak loop's assumptions about the
standard macOS shell and SSH executable. The native filesystem query still runs;
only two literal paths at one verified executable callsite receive the platform
correction. Platform, UUID, bundle, version and build must all match. Other
filesystem calls and subsequent environment checks retain native behavior.
`Compatibility/test-mac-environment.sh` covers these guards and forwarding.
The runtime comparison confirmed a normal environment report with this option;
RTC server removal continued in the tested Lives. The underlying removal trigger
requires further evidence from the session service.
`PlayCoverLiveAuthDiagnostics` enables a separate passive observer at TRTC room
entry and role changes for the verified executable UUID and Catalyst build.
It checks every public `IRTCParams` getter, records only fixed categories and
presence flags, and compares the manager's primary token DTO with its main
cloud's SDK arguments through bounded Swift stored-field reflection. PK
sub-cloud tickets are inspected independently; the primary DTO is not their
comparison source. Tencent TLS 2 tickets are decoded
only in memory, with compressed and decoded size limits. Reports contain claim
equality, relative expiry, room addressing mode and receive/publish privilege
flags. Parsing does not verify a signature; signatures are never generated or
changed. Credentials, account IDs, room IDs and decoded bodies are never logged.
Fixed summaries are split into numbered JSON chunks below the unified-log
argument limit; tests reconstruct every leaf to detect truncation or omissions.
`Compatibility/test-auth-ticket-inspector.sh`,
`Compatibility/test-live-auth-reflection.sh` and
`Compatibility/test-live-auth-diagnostics.sh` cover malformed input, limits,
redaction and native-call forwarding. API diagnostics also compare the HTTP
server clock with the client clock using a bounded relative difference.
`Compatibility/build-native-baseline.sh OUTPUT_DIRECTORY [--mac-environment]`
builds a comparison library with only the two keychain adapters; the optional
flag adds the narrow macOS environment correction. This baseline contains no
UIKit, screen-capture, recording or RTC hooks. It is a diagnostic control, not a
replacement for the full library.
On Mac, horizontal wheel/trackpad scrolling and mouse dragging use Live's existing
left/right actions; enabled child controls and gift grids keep their own input.
The comment editor ignores passive pointer hit tests when deciding whether to
dismiss, and remains visible with physical-keyboard focus. Focused checks are in
`Compatibility/test-live-scroll.sh` and `Compatibility/test-live-comments.sh`.

The **Metas** menu can restrict the Live viewer to confirmed native gift goals.
Some discovery entries omit their goal fields, so an unconfirmed entry is treated
as unknown. An explicit search checks up to ten rooms through the app's normal
navigation and stops when it confirms a goal. Search can be cancelled, and
**Mostrar todos** restores normal browsing. Confirmations are kept briefly in
memory, matched to the current room/session, and never written to files or logs.
The filter does not infer goals from speech, captions, gift totals, or wishlists.
Completed goals remain eligible while their native target is configured.
The read-only Swift reader and navigation checks are covered by
`Compatibility/test-live-goal-reflection.sh` and
`Compatibility/test-live-goal-filter.sh`.

The **Grupos** menu opens Clapper's native creator search and the group list for
the currently open public profile. Chat groups are associated with creators;
this does not provide a global group-name directory. Joining, approvals and any
paid access stay in Clapper's own screens. The menu also explains Clapper's
announced retirement of Clubs and Fam Tiers and links to its official notice.
`Compatibility/test-group-search.sh` checks the scoped navigation, profile
selection and first-use guide without joining any groups.
The search adapter waits for the native Users/Video pager to have a valid
selection before submitting a delayed search. This avoids the original
controller's negative array index during first layout on Mac. It preserves
the selected tab and uses the native search flow; readiness and cancellation
checks are in `Compatibility/test-search-compatibility.sh`.

In a supported Live, **Grabación** offers **Vídeo principal** or **Todos los
participantes visibles**. Choose the mode, then **Iniciar grabación del live…**
and select an MP4 destination with macOS's Save dialog. **Detener y guardar**
closes and checks both media tracks before publishing the file. If the chosen
location becomes unavailable or its file changes while recording, the clip
remains available under **Guardar grabación pendiente…**.
Pending clips are kept in private Application Support storage and restored after
relaunch, including unfinished exports from the earlier temporary location.
Pending exports do not block a new recording. Each clip keeps its own private
directory; the recording menu shows the pending count and saves them in order
when recording is idle. Cancelling an export leaves the remaining clips queued.
Exports coordinate access to the selected file; they do not require permission
to create other files alongside it. Replacements use the system-provided
item-replacement directory and retain the recording source until export succeeds.

Recording uses received media rather than the screen or microphone: Agora's
native remote recorder, or Tencent's existing pixel-buffer renderer and mixed
playback audio. The additional Live/CDN players use their native MP4 recorder
for the stream already playing in the visible room. Comments, controls and gift animations are not rendered into the
file. The all-participants mode uses the current video layout and stops when
its source/layout changes. Incompatible rendering paths or mixed RTC engines
are rejected rather than producing a screen recording. The writer, composition,
SDK adapters and file publishing have isolated checks under `Compatibility/`;
codec and CoreImage checks need access to the Mac's media services.
For rooms with several separate CDN players, select **Vídeo principal**;
the all-participants mode does not silently omit those additional players.

**Privacidad → Enmascarar ahora** (⇧⌘H) covers the app with the supplied WMS Flow
image and silences local playback. Click the cover once, or choose **Mostrar
contenido**, to reveal it and restore the app's latest playback volume.
**Modo manual** and **Automático al perder el foco** are persistent settings.
The automatic mode keeps the cover on when returning to the app until clicked.
The cover does not leave the Live, hide its media views, pause playback or stop
the recorder. Standard AVFoundation players use local mute/gain; Agora uses its
playout controls, while Tencent copies recording PCM before silencing the
speaker buffer. An output-control failure displays a warning on the cover.
Cover, focus, playback and recording checks are under `Compatibility/`.

The standalone Clapper copies use the blue warehouse icon in `Compatibility/Icons`.
`python3 Compatibility/Icons/apply-icon.py` previews the affected output bundles;
`--apply` stages, signs and verifies them while retaining backups.

For Facebook login, this build adapts the SDK's private keychain storage to the
encrypted macOS keychain when an ad hoc signature cannot use the iOS keychain.
The SDK's challenge, nonce and PKCE checks remain active. Entries use a separate
PlayCover namespace; the adapter writes no session values to app files or logs.
This Clapper profile disables PlayChain's file-backed replacement.
The isolated keychain checks are available in `Compatibility/test-facebook-keychain.sh`;
they use fresh test entries and remove them afterward.

The Live SDK also persists a separate RSA key. For its exact private-key tag,
the adapter first uses the original Security API and falls back to the encrypted
macOS keychain only when the ad hoc app lacks the required keychain identity.
The app still generates its own RSA-2048 key and validates and decrypts Live
responses itself. No keys, headers or Live payloads are written to files or logs.
`Compatibility/test-live-keychain.sh` checks the fallback in a separate sandboxed
process using a fresh test tag, then removes only its own test entries.

To prepare a separate Clapper app directly from an already unencrypted IPA on an
Apple Silicon Mac with Xcode installed:

```sh
bash Compatibility/build.sh output/Compatibility
python3 Compatibility/prepare-clapper.py \
  --ipa /path/to/Clapper.ipa \
  --output output/Clapper.app \
  --library output/Compatibility/ClapperCompatibility.dylib
```

The preparation command preserves the IPA and refuses to replace an existing
output. It converts the bundled binaries to Mac Catalyst, repairs Swift UIKit
library paths, and verifies the app's ad hoc signature. Run the capture-state and
notification integration checks with `bash Compatibility/test.sh`.

<p align="right"><a href="#top">⬆️ Back to top️</a></p>



<!-- LICENSE -->
## License

Distributed under the GPLv3 License. See `LICENSE` for more information.



<!-- CONTACT -->
## Contact

Lucas Lee - playcover@lucas.icu

Depal - depal@playcover.io




<!-- ACKNOWLEDGMENTS -->
## Libraries Used

These open source libraries were used to create this project.

* [inject](https://github.com/paradiseduo/inject)
* [PTFakeTouch](https://github.com/Ret70/PTFakeTouch)
* [DownloadManager](https://github.com/shapedbyiris/download-manager)
* [DataCache](https://github.com/huynguyencong/DataCache)
* [SwiftUI CachedAsyncImage](https://github.com/bullinnyc/CachedAsyncImage)

* Thanks to @iVoider for creating such a great project!

<p align="right"><a href="#top">⬆️ Back to top️</a></p>



<!-- MARKDOWN LINKS & IMAGES -->
[contributors-shield]: https://img.shields.io/github/contributors/PlayCover/PlayCover.svg?style=for-the-badge
[contributors-url]: https://github.com/PlayCover/PlayCover/graphs/contributors
[forks-shield]: https://img.shields.io/github/forks/PlayCover/PlayCover.svg?style=for-the-badge
[forks-url]: https://github.com/PlayCover/PlayCover/network/members
[stars-shield]: https://img.shields.io/github/stars/PlayCover/PlayCover.svg?style=for-the-badge
[stars-url]: https://github.com/PlayCover/PlayCover/stargazers
[issues-shield]: https://img.shields.io/github/issues/PlayCover/PlayCover.svg?style=for-the-badge
[issues-url]: https://github.com/PlayCover/PlayCover/issues
[license-shield]: https://img.shields.io/github/license/PlayCover/PlayCover.svg?style=for-the-badge
[license-url]: https://github.com/PlayCover/PlayCover/blob/master/LICENSE
