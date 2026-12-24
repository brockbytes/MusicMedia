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

## 1. Core Features

These features exist in the current app, or were implemented in this line of work and must be preserved.

### Nearby discovery

- Nearby uses MultipeerConnectivity to show what people around the user are listening to.
- Nearby rows show song title, artist, album art, username, and elapsed playback time.
- Listening privacy applies: private listening is not shared.
- Nearby currently-playing posts wait for the listen threshold. A skipped song is not broadcast.

### Friends

- Users can send and accept friend requests, list friends, and remove friends.
- Friends see a friend's currently playing song when listening privacy allows it.
- Friend rows use `ElapsedPlaybackTimeView` for elapsed time.
- Friends currently-playing posts wait for the listen threshold.

### Activity feed

- Activity shows incoming friend requests and recent activity.
- Current activity types: `friendRequestAccepted`, `newFollower`.
- Unread rows are visually distinct. Tapping an activity row can open the actor's profile.

### Inbox / messaging

- Inbox lists conversations with friends.
- Users can compose a conversation and send text messages.
- Conversations are limited to mutual friends by current Firestore rules.

### Profile

- Own profile header shows photo, display name, bio, posts, followers, following, and social links.
- Users can edit profile, photo, bio, and social links.
- Navigation bar is compact: username on the left, settings gear on the right. Profile does not use the collapsing large-title pattern.
- Own profile shows Currently Playing immediately from local playback, with no listen threshold.
- Own profile shows Pinned favorites and Recent Plays recorded by MusicMedia.
- Other users' profiles show currently playing when privacy allows. Play history and pins are currently owner-only in Firestore.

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
- Settings includes listening privacy, permissions, sign out, and delete account.

---

## 2. Planned Features

Do not implement these until the user explicitly starts the work.

### Apple Music library / recently played / playlist import

- Bookmarked. Requires a paid Apple Developer team and MusicKit enabled on the App ID.
- Import library songs and albums, recently played items, and user playlists.
- User chooses what appears on the profile.
- See `docs/apple-music-import-design.md`.

### Discovery Counter / Put You Onto

- Bookmarked. Design only.
- Every song row can share a link containing sharer identity and song identity.
- Opening a link does not count.
- Credit is given only when the recipient explicitly saves the song to Apple Music through MusicKit, and the song was not already in their library.
- Profile badge: "put you onto N songs".
- Requires paid team / MusicKit library access.

### Activity feed items for shared-song saves

- A qualifying discovery save must appear in the sharer's Activity feed.
- Planned type: `sharedSongSaved`.
- Copy example: "alex saved a song you shared" with the song title on a second line.
- Not implemented.

### Popularity signals

Planned, not implemented. Candidate profile signals:

- Follower count badge
- Total listens
- Top genre or artist tag

Listen counts must use committed listens after the threshold, not raw song changes or link opens.

---

## 3. Technical Constraints

- Firestore rules must be published before play history or pinned songs can save. Local `firestore.rules` is not enough.
- Current owner-only rules cover `users/{uid}/playHistory` and `users/{uid}/pinnedSongs`. Now-playing reads respect listening privacy.
- Email is private. It lives on `users/{uid}/private` and must not be written to the public user document. Rules block public email writes.
- Listening privacy controls whether other users can see currently playing: Everyone, Friends, or Nobody.
- Sign in with Apple is required before App Store release if Google Sign-In is offered.
- Sign in with Apple needs a paid Apple Developer team. The personal free team cannot use it.
- Full MusicKit library import, catalog tokens, and library-save discovery also need the paid team.
- Personal-team development can continue now-playing, social, and profile work, but cannot ship Sign in with Apple or library import.
- Nearby broadcasting is limited on Simulator. Device testing is required for real peer discovery.
- Current song IDs from the system player can change for the same track. History writes should not assume a permanent Apple Music catalog ID until import work lands.

---

## 4. Design Principles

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

## 5. Open Questions

- When should Apple Music library import start, relative to paid-team setup and Sign in with Apple restoration?
- Which popularity signal ships first: follower count badge, listens total, or top genre/artist tag?
- Discovery counter details still to confirm at implementation time: universal link vs custom URL scheme, MusicKit catalog matching when the system-player song ID is unstable, and privacy defaults for the public "put you onto" badge.
- Should play history and pins remain owner-only, or later become visible on other profiles under listening privacy?
- Should the listen threshold stay in UserDefaults, or later sync through the user's Firestore settings?

---

## Agent checklist

Before changing MusicMedia:

1. Read the latest committed version of this file.
2. Read `docs/apple-music-import-design.md` before any Apple Music import or discovery work.
3. Do not implement planned features unless the user explicitly starts them.
4. Keep own currently-playing display ungated, and keep history/social posts behind the user's listen threshold.
5. Publish Firestore rules when adding collections or changing access.
6. Do not put email or other private account fields on the public user document.
7. Update this backlog, and commit that update when the user asks for a commit, if the change alters features, constraints, or principles.
