# MusicMedia Requirements Backlog

This document is the source of truth for MusicMedia product requirements, constraints, and open questions. Any AI agent, including a future Grok Bot interfacing with Grok Build, must read this file before making changes.

It is version-controlled in this repository. Update it whenever features, planned work, constraints, or design principles change, then commit that update. Future agents must read the latest committed version of this file, not an older local copy or an earlier conversation summary.

Related design detail for bookmarked Apple Music import and discovery work lives in [`docs/apple-music-import-design.md`](apple-music-import-design.md). If the two documents disagree, this backlog wins for product intent; the design doc wins for implementation sketches of unimplemented features.

App identity:

- Platform: iOS SwiftUI, deployment target 18.0
- Bundle ID: `com.brockton.MusicMedia`
- Firebase project: `musicmedia-30f87`
- Current Apple signing: personal / free team unless a paid team is explicitly available
- Do not commit unless the user asks. Do not implement bookmarked features unless the user explicitly starts that work.

---

## 1. Core Thesis

MusicMedia's primary product is social connection through music, not music playback.

Every music service ships a profile nobody uses because music is the product and people are secondary. MusicMedia inverts this: people are the product, and music is the signal that connects them.

This means:

- Social features take priority over music-source integrations. Nearby discovery, Friends, Activity, profiles, and Put You Onto come before Apple Music, Spotify, or Android work.
- Music app integrations are interchangeable plumbing. The social graph and discovery mechanics are the moat.
- When prioritizing any feature or deciding what to build next, ask whether it strengthens the social layer first.
- The biggest audience goal is combining every music app into one social platform to reach the largest possible audience: everyone, not just Apple Music or Spotify users. Apple Music, Spotify, and eventually other integrations are means to that end. Each integration widens the funnel. The social layer is what retains users across services.

---

## 2. Core Features

These features exist in the current app, or were implemented in this line of work and must be preserved.

### Nearby discovery

- Nearby uses MultipeerConnectivity to show what people around the user are listening to.
- Nearby rows show song title, artist, album art, username, and elapsed playback time.
- Discoverable and Public users appear in Nearby with their song. Private users appear there only to friends. See [Profile privacy](#profile-privacy).
- Each account has one Nearby row. A peer that disconnects is removed after about 20 seconds unless it reconnects.
- Nearby currently-playing posts wait for the listen threshold. A skipped song is not broadcast.

### Friends

- Users can send and accept friend requests, list friends, and remove friends.
- Friends see a friend's currently playing song in every privacy mode.
- Friends and Nearby use the same row, `ListenerRow`. Change rows there so both lists stay the same.
- Tapping a friend's username opens their profile. Rows have no arrow.
- Friends currently-playing posts wait for the listen threshold.

### Activity feed

- Activity shows incoming friend requests and recent activity.
- Current activity types: `friendRequestAccepted`, `newFollower`.
- Unread rows are visually distinct. Tapping an activity row opens the actor's profile. Rows have no arrow.
- Activity times read "Just now", then minutes, hours, or days. They never count seconds.

### Inbox / messaging

- Inbox lists conversations with friends.
- Users can compose a conversation and send text messages.
- Conversations are limited to mutual friends by current Firestore rules.
- Inbox rows show the username and a summary of the last activity. When the current user acted last, the summary is "Sent" or "Read". Unread incoming rows are bold with a count badge, capped at "9+".
- Double-tap a message to react with a heart. Hold a message for an Instagram-style overlay: blur scrim, emoji bar above the bubble, and an action card below with timestamp, Reply, Forward, Copy, Delete for you, Report, and More. Each person has one reaction per message. Choosing the same emoji again removes it.
- The + in the emoji bar opens every emoji, with search and recents.
- Reply quotes a message in the composer and saves its ID as `replyToMessageId`. The sent bubble shows the original above it, and tapping that scrolls to the original. If the original is missing or the viewer deleted it, the quote reads "Message unavailable".
- Delete for you opens selection mode with that message checked, then asks for confirmation. It removes the messages, and their Inbox preview, on all of that user's devices. The other person still has them. Records are in `users/{uid}/private/hiddenMessages_{conversationId}`.
- Report and More are placeholders.
- Sliding the chat left shows the time of each message on the right. Messages you sent slide left to make room. Received messages stay where they are. Releasing snaps your messages back. Mostly vertical drags still scroll.

Planned Inbox work, modeled on Instagram. Build one at a time, in this order:

| # | Feature | Status |
|---|---|---|
| 1 | Message reactions | Built and rules deployed, not tested on a device |
| 2 | Send a song as a card with artwork that opens the save screen | Not started |
| 3 | Chat screen layout: date labels, "Seen", avatars, profile from the header, jump to latest, no tab bar or mini player | Built, not tested on a device |
| 4 | Typing indicator | Not started |
| 5 | Reply to a specific message | Built, not tested on a device |
| 6 | Unsend a message | Not started |
| 7 | Search the Inbox | Not started |
| 8 | Mute and delete conversations | Not started |
| 9 | Send a playlist | Not started |
| 10 | Send photos | Not started |
| 11 | Voice messages | Not started |
| 12 | Group chats | Not started |
| 13 | Message requests from non-friends | Needs a decision, since messaging is friends only today |

### Profile

- Own profile header shows photo, display name, bio, posts, followers, following, and social links.
- Users can edit profile, photo, bio, and social links.
- Navigation bar is compact: username on the left, settings gear on the right. Profile does not use the collapsing large-title pattern.
- Own profile shows Currently Playing immediately from local playback, with no listen threshold.
- Own profile shows Pinned favorites and Recent Plays recorded by MusicMedia.
- Other users' profiles show currently playing, and show history and pins when the privacy mode allows. See [Profile privacy](#profile-privacy).
- Users can upload their own profile picture. Storage rules require a signed-in user, their own user ID in the file name, an image type, and a size under 5 MB.

### Profile privacy

Decided December 29, 2026. Settings has three mutually exclusive modes: Private, Discoverable, and Public. New users start on Discoverable. "Anyone" means anyone signed in. Friends see the full profile, and each other in Nearby, in every mode.

What a non-friend can see:

| Content | Public | Discoverable | Private |
|---|---|---|---|
| Appears in Nearby | Yes | Yes | No, search only |
| Photo and at-name | Yes | Yes | Yes |
| Display name on the profile | Yes | No | No |
| Currently playing song | Yes | Yes | Yes |
| Social links | Yes | Yes | Yes |
| Top-section counts: posts, followers, following | Yes | Yes | Yes |
| Follower and following lists | Yes | No | No |
| Bio | Yes | Yes | No |
| Pinned songs and Recent Plays | Yes | No | No |

- History follows the profile mode and has no separate setting. Decide the privacy of each new type of profile content individually, when it is built.
- Counts added to the top section later are visible in every mode. On Discoverable and Private, non-friends see counts as plain numbers that do not open anything.
- All modes use the same header layout: photo on the left, name and counts beside it, bio underneath on the left. Non-friends of Discoverable and Private users see the at-name in place of the display name.
- Do not show a label saying which privacy mode a user is in.
- `publicProfiles/{uid}` holds the fields anyone signed in can read. `users/{uid}` holds the full profile, readable only by the owner, friends, or anyone when the user is Public. Display names are on the public card so search by name works, even where the app hides them.
- Adding someone as a friend requires an accepted friend request, enforced by the rules.

Status as of December 29, 2026:

| Item | App code | Rules |
|---|---|---|
| History hidden from non-friends on Discoverable and Private | Done, seen working on the simulator | Deployed |
| Social links visible in every mode | In the pending build, not tested on a device | Deployed |
| Public counts, with lists limited to Public or friends | Done; counts seen on the simulator, lists not tested | Deployed |
| Shared header layout, with the bio on Discoverable only | In the pending build, not tested on a device | Bio rule deployed; layout needs none |
| One Nearby row per account, removed about 20 seconds after disconnect | In the pending build, not tested on a device | None needed |
| Private users appear in Nearby to friends only | Builds, not tested on a device | None needed |
| Profile picture upload | Done, seen working | Storage rules deployed |

No rules are waiting to be deployed. Live versions: Firestore `1ae371dc-bbc1-4978-a0b6-3b94e2beba17`, Storage `f30409bd-1fd2-492e-ba59-f72895d7041f`.

### Now Playing

- Mini player is always available while a song is current.
- Tapping the mini player opens Now Playing.
- Now Playing supports skip, pause, play, and pin/unpin.
- Mini player and Now Playing show elapsed time through `ElapsedPlaybackTimeView`.
- Own currently-playing display is immediate, even if the user skips after a couple of seconds.

### Play history and listen threshold

- A song change is not a listen.
- MusicMedia counts only time while the current song is actually playing. Paused time does not count.
- Default threshold is 15 seconds.
- After the threshold, the song is written to `users/{uid}/playHistory`, appears in Recent Plays, and may count as a listen for later discovery or popularity features.
- Skipping before the threshold writes nothing.
- Recent Plays show title, artist, album art, and relative time ago. They do not show a live duration timer.
- Album art must be persisted with history entries through `ArtworkStore` / `artworkData`. Question-mark placeholders are a bug.

### Pinned favorites

- Users can pin or unpin the current song from Now Playing.
- Pins are stored at `users/{uid}/pinnedSongs`.
- Own profile shows a Pinned section when pins exist.

### Listen commit indicator

- When a song crosses the listen threshold and locks into history and social posts, own currently-playing UI shows a subtle signal.
- Current treatment: a brief green glow on the song row plus a small checkmark.
- The signal appears on the mini player and the own-profile Currently Playing row.
- It must stay noticeable without being distracting.

### Adjustable threshold

- Settings has a Listen threshold slider from 5 to 60 seconds, default 15.
- The value is stored in UserDefaults and read by `ListeningHistoryManager.minimumListenDuration`.
- The same value gates both the play-history write and Nearby / Friends currently-playing posts.

### Shared elapsed playback timer

- `ElapsedPlaybackTimeView` is the single elapsed-time component.
- Use it on own profile currently playing, Friends, Nearby, mini player, and Now Playing.
- Local playback uses `MusicManager.playbackTime`. Remote elapsed time is estimated from playback start time and capped at duration.

### Tab chrome

- Nearby, Friends, Activity, and Inbox use collapsing large titles.
- Large titles appear only when scrolling up. They are hidden at rest and when scrolling down.
- Do not add redundant tab-name headers above the list content.
- Keep existing tab actions: Friends add, Inbox compose, Activity request count.
- Profile keeps the compact username + settings bar. Do not apply large titles to Profile.

### Apple Music access today

- MusicKit / MediaPlayer are used for now playing only: current song, playback state, skip, pause, and artwork.
- The app does not read the Apple Music library, recently played list, or playlists.
- Do not add library import code until that work is explicitly started.

### Auth and account

- Email/password, Google Sign-In, and a Sign in with Apple button exist in the auth UI.
- New federated users complete a username profile before entering the app.
- Settings includes profile privacy, permissions, sign out, and delete account.

---

## 3. Planned Features

Do not implement these until the user explicitly starts the work.

### Apple Music library / recently played / playlist import

- Bookmarked. Requires a paid Apple Developer team and MusicKit enabled on the App ID.
- Import library songs and albums, recently played items, and user playlists.
- User chooses what appears on the profile.
- See `docs/apple-music-import-design.md`.

### Discovery Counter / Put You Onto

- Implemented in the app: ambient Nearby/Friends tap-to-save, optional share buttons and `musicmedia://s/{shareId}` links, MusicKit library save, discovery events, profile badge, and Activity items.
- A share button is optional. Tapping another user's currently playing song on Nearby or Friends and saving it credits that streamer.
- Opening a link or tapping a row without saving does not count.
- Credit is given only when the recipient explicitly saves the song to Apple Music through MusicKit, and the song was not already in their library.
- Profile badge: "put you onto N songs".
- MusicKit library save still depends on Apple Music authorization and may require the paid developer team.
- Universal links on `musicmedia.app` are not set up yet.

### Activity feed items for shared-song saves

- A qualifying discovery save appears in the sharer's Activity feed.
- Type: `sharedSongSaved`.
- Copy example: "alex saved a song you shared" with the song title on a second line.

### Popularity signals

Planned, not implemented. Candidate profile signals:

- Follower count badge
- Total listens
- Top genre or artist tag

Listen counts must use committed listens after the threshold, not raw song changes or link opens.

---

## 4. Technical Constraints

- Firestore rules must be published before play history or pinned songs can save. Local `firestore.rules` is not enough.
- Only the owner can write `users/{uid}/playHistory` and `users/{uid}/pinnedSongs`. Reads follow the profile privacy mode. Anyone signed in can read now playing.
- Email is private. It lives on `users/{uid}/private` and must not be written to the public user document. Rules block public email writes.
- The privacy mode is stored in `listeningPrivacy` as `private_`, `discoverable`, or `public_`. The retired `friendsOnly` value is read as Private.
- Every account must open a build with public profile cards once before others can find it in search.
- Sign in with Apple is required before App Store release if Google Sign-In is offered.
- Sign in with Apple needs a paid Apple Developer team. The personal free team cannot use it.
- Full MusicKit library import, catalog tokens, and library-save discovery also need the paid team.
- Personal-team development can continue now-playing, social, and profile work, but cannot ship Sign in with Apple or library import.
- Nearby broadcasting is limited on Simulator. Device testing is required for real peer discovery.
- Current song IDs from the system player can change for the same track. History writes should not assume a permanent Apple Music catalog ID until import work lands.

---

## 5. Design Principles

- Do not post every skipped song. History, Recent Plays, listen counts, Nearby posts, Friends currently-playing posts, and other social or discovery effects wait for the listen threshold.
- Own currently playing is always instant: mini player, Now Playing, and the Currently Playing row on the user's own profile. No threshold on that display.
- After a song locks in, show the listen-commit glow and checkmark on own currently-playing UI.
- Recent Plays show static relative time ago, not a live elapsed timer.
- Album art must persist with history and pin entries.
- Use `ElapsedPlaybackTimeView` everywhere elapsed playback time is shown.
- Nearby, Friends, Activity, and Inbox should not show a redundant tab-name header at rest.
- Large titles on those four tabs appear only while scrolling up.
- Profile stays username + settings gear.
- Discovery credit is for confirmed saves, not opens, previews, or impressions.
- Imported Apple Music library data is more sensitive than the current song and stays user-controlled.
- Prefer the user's stated scope. Do not add unsolicited profile exploration or extra features.

---

## 6. Open Questions

- When should Apple Music library import start, relative to paid-team setup and Sign in with Apple restoration?
- Which popularity signal ships first: follower count badge, listens total, or top genre/artist tag?
- Discovery counter details still to confirm at implementation time: universal link vs custom URL scheme, MusicKit catalog matching when the system-player song ID is unstable, and privacy defaults for the public "put you onto" badge.
- Should non-friends see the "put you onto N songs" line on Discoverable and Private profiles? It is hidden from them today.
- Should the listen threshold stay in UserDefaults, or later sync through the user's Firestore settings?

---

## 7. Cross-Platform Constraints

1. The long-term goal is Android support. iOS is the current platform.
2. Sooner than Android, MusicMedia should incorporate Spotify alongside Apple Music as a music source.
3. When adding any new feature, evaluate portability. Features that depend on Apple-only APIs, including MusicKit library writes, iOS-specific entitlements, and Sign in with Apple, are higher risk for cross-platform work. Design those features with abstraction layers, or flag them as iOS-only.
4. The Put You Onto discovery credit flow currently depends on MusicKit library-save detection. On Spotify or Android, that credit path needs a different detection mechanism, such as Spotify's API or a manual confirm.
5. The now-playing elapsed timer and play history threshold logic are platform-agnostic and portable.
6. Firestore, the social graph, Activity feed, profiles, and messaging are already backend-based and portable.

---

## Agent checklist

Before changing MusicMedia:

1. Read the latest committed version of this file, starting with the Core Thesis.
2. Ask whether the proposed work strengthens the social layer before music-source or playback work.
3. Read `docs/apple-music-import-design.md` before any Apple Music import or discovery work.
4. Do not implement planned features unless the user explicitly starts them.
5. Keep own currently-playing display ungated, and keep history/social posts behind the user's listen threshold.
6. Publish Firestore rules when adding collections or changing access.
7. Do not put email or other private account fields on the public user document.
8. Update this backlog, and commit that update when the user asks for a commit, if the change alters features, constraints, or principles.
9. Evaluate portability before adding a feature. Flag Apple-only APIs as iOS-only or isolate them behind an abstraction.
