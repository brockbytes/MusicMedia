# Apple Music Import Design

Status: bookmarked for later. This document is a plan only. No library, recently played, or playlist import code should be added until this work is explicitly started.

## What exists now

MusicMedia already uses MusicKit and MediaPlayer for the system player:

- `MusicAuthorization` for Apple Music permission
- `SystemMusicPlayer` and `MPMusicPlayerController.systemMusicPlayer` for the current song, playback state, skip, and pause
- On-device play history recorded only after a minimum listen time
- Pinned favorites chosen from the now playing screen

### Listen threshold

A song change alone is not a listen. MusicMedia starts a pending play when the current song changes, then counts only time while that song is actually playing. The default threshold is 15 seconds. Users can change it in Settings with a slider from 5 to 60 seconds. The chosen value is stored in UserDefaults and read by `ListeningHistoryManager.minimumListenDuration`, which gates both the play-history write and Nearby or Friends currently-playing posts.

- If the user skips before the current threshold, no `PlayHistoryEntry` is written, and the song is not posted to Nearby or Friends.
- Paused time does not count.
- After the threshold of actual playback, the song is committed to play history, appears in Recent Plays, is posted to Nearby and Friends as currently playing, and can count as a listen for later discovery or popularity features.
- The currently playing display stays immediate. The mini player, Now Playing view, and the currently playing row on the user's own profile always show the current song right away, even if the user skips after 2 seconds. Only the play-history write, recent-plays appearance, listen counts, Nearby and Friends currently-playing posts, and other social or discovery effects wait for the user's listen threshold.

Discovery and popularity counts should use this same committed-listen definition, not raw song changes or link opens.

That current access only sees what is playing on the device right now. It does not read the user's Apple Music library, recently played list, or playlists.

## Goal

Later, let a user import Apple Music listening data into MusicMedia so a profile can show more than the current song and the plays MusicMedia itself observed.

Import targets:

1. Library songs and albums the user has saved
2. Recently played songs, albums, and stations
3. User playlists

Imported items should stay under the user's control. The user chooses what appears on the profile.

## Required Apple setup

This import depends on a paid Apple Developer team.

- MusicKit must be enabled as an App ID service for `com.brockton.MusicMedia`
- The app must be signed with a paid team; the current free personal team cannot ship the full MusicKit configuration
- `NSAppleMusicUsageDescription` is already present and should stay
- MusicKit authorization is required before any catalog or library request

MusicKit library APIs do not use a separate OAuth scope string like a web API. Access is granted through MusicKit authorization on device. Catalog search, if added later for matching imported titles, also requires MusicKit and an Apple Music developer token from the paid team.

Do not start import work until:

1. A paid Apple Developer team is available
2. MusicKit is enabled on the App ID
3. Sign in with Apple and the rest of the production signing setup are restored as needed

## MusicKit APIs to use later

These are the intended APIs. They are not implemented.

- Library songs: `MusicLibraryRequest<Song>()`
- Library albums: `MusicLibraryRequest<Album>()`
- Library playlists: `MusicLibraryRequest<Playlist>()`
- Recently played: `MusicRecentlyPlayedRequest<Song>()` and, if useful, recently played containers
- Optional catalog lookup: `MusicCatalogResourceRequest` only to fill missing artwork or IDs after a library item is selected

Keep the first import pass on-device. Fetch from MusicKit, let the user pick items, then store only the chosen MusicMedia records in Firestore.

## Data to store after import

Reuse the current song fields where possible:

- Apple Music / MusicKit id
- Title
- Artist
- Album title
- Duration
- Artwork kept on device or loaded from a MusicKit artwork URL at display time
- Source marker such as `appleMusicLibrary`, `appleMusicRecentlyPlayed`, or `appleMusicPlaylist`
- Imported-at timestamp

Suggested Firestore layout, still scoped to the user document:

- `users/{uid}/importedSongs/{songId}`
- `users/{uid}/importedPlaylists/{playlistId}`
- Optional `users/{uid}/importState/current` for last import time and selected sources

Do not put the full Apple Music library on the public user document.

## Privacy

Imported library data is more sensitive than the current song.

- Default imported items to owner-only
- Let the user choose which imported songs or playlists appear on the profile
- Respect the existing listening privacy setting: public, friends only, or private
- Provide a clear remove/import-again path

## Rough profile UI sketch

Own profile, top to bottom:

1. Existing header: photo, name, bio, posts, followers, following
2. Currently Playing
3. Pinned favorites
4. Recent plays recorded by MusicMedia
5. Imported section, hidden until the user imports something
   - A compact "From Apple Music" header
   - Recently played row or horizontal artwork strip
   - Pinned or featured playlist cards
   - A "Manage import" button

Import flow sketch:

1. Settings or Edit Profile: "Import from Apple Music"
2. Explain that MusicMedia will read library, recently played, and playlists
3. Request MusicKit authorization if needed
4. Show three toggles: Library, Recently Played, Playlists
5. Preview the fetched items and let the user select what to keep
6. Save the selection and show it on the profile

Other people's profiles should show imported items only when privacy allows, and only the items the owner chose to share.

## Out of scope until this plan is started

- MusicKit library or recently played requests
- Playlist import
- Catalog search
- Apple Music developer token server
- Automatic continuous sync of the full library

The current play history and pin features should keep using system-player now playing data only.

## Discovery Counter / Put You Onto

Status: implementation started. Discovery is ambient: seeing someone else's currently playing song on Nearby or Friends is enough. A share button and `musicmedia://s/{shareId}` links remain optional extras. Universal links on `musicmedia.app` are still later work.

### Concept

When a user sees another person's currently playing song on Nearby or Friends, they can tap that song row and save it to their Apple Music library. That tap-and-save credits the original streamer. A manual share link is not required.

The streamer's profile shows a running total, framed as:

> put you onto 12 songs

The point is credit for taste, not link traffic. Opening a profile, viewing a row, or opening a share link does not count. Only a confirmed library save counts.

### Ambient discovery flow

1. A nearby listener or friend sees another user's currently playing song row.
2. They tap that song row.
3. MusicMedia shows the song and a Save to Apple Music action, naming the streamer.
4. After MusicKit authorization, the app adds the song to the listener's library.
5. Only after that save succeeds does the app write a discovery event crediting the streamer, increment their discovery count, and create an Activity item.

The optional share button can still create a link. Opening that link uses the same save-and-credit flow. If the listener is the original streamer, do not count a self-save.

### Optional share flow

1. User taps Share on a song row.
2. MusicMedia creates a share record and a `musicmedia://s/{shareId}` link.
3. Recipient opens the link and can save the song through the same MusicKit flow.
4. Credit still requires a confirmed library save.

### Data model

Keep this off the public user document except for the cached total.

`shareLinks/{shareId}`

- `shareId`
- `sharerUserId`
- `songId`
- `title`
- `artist`
- `albumTitle`
- `createdAt`
- `isActive`

`users/{sharerUserId}/discoveryEvents/{eventId}`

- `eventId`
- `shareId`
- `sharerUserId`
- `recipientUserId`
- `songId`
- `title`
- `artist`
- `savedAt`
- `source` = `shareLinkSave`, `nearbySave`, or `friendSave`
- `shareId` may be empty for ambient Nearby or Friends saves

`users/{sharerUserId}`

- `discoveryCount` cached integer, incremented only when a new qualifying save is recorded

Uniqueness rule: one recipient can credit a sharer once per song. A second save of the same song by the same recipient does not increase the count. The same recipient saving a different song from the same sharer does count.

Suggested event ID: `{recipientUserId}_{songId}` so duplicate saves cannot create a second credit.

### MusicKit save-detection flow

This depends on the same paid Apple Developer / MusicKit setup described above.

1. Recipient taps a Nearby or Friends song row, or opens an optional share link.
2. App resolves the song, using the stored song ID or a MusicKit catalog lookup if needed.
3. App requests MusicKit authorization if it is not already granted.
4. App calls the MusicKit library-add API for that song. This is a future API use, not current system-player access.
5. Treat the save as successful only if MusicKit reports success, or if a follow-up library check shows the song is now in the recipient's library because of this action.
6. In one transaction, write the discovery event, increment `discoveryCount`, and create the sharer's Activity item.
7. If the song was already in the recipient's library before the save, do not count it. The recipient did not discover it through this share.

Do not infer a save from:

- opening a share link
- tapping a song row without saving
- playing a preview
- viewing the streamer's profile
- the song appearing in recently played

### Privacy

- Count only explicit saves, never link opens or impressions.
- The public profile shows the total, not a list of recipients.
- The sharer's private Activity feed may name the saver, because that feed is visible only to the sharer.
- A user can turn the badge off, or set it to friends-only, using the existing listening-privacy style controls.
- Share links should not expose email or other private account fields.
- Recipients should see who shared the song, since that is the point of the link, but the sharer should not get a silent surveillance feed of opens.
- Self-shares and saves of songs already in the library do not count.
- Deleting an account should delete that user's share links and discovery events, and should not leave recipient IDs on another user's public profile.

### Profile UI sketch

Own profile and other profiles, under the existing header stats:

```
brockton.carnes
[photo]  brockton
         0 Posts    0 Followers    0 Following
         put you onto 12 songs
```

Badge behavior:

- Hidden when the count is 0
- Tapping it can later open a private list of songs the user put people onto
- Other people see the same total if privacy allows
- The share button on each song row is a small square-and-arrow icon, separate from pin and playback controls

Share sheet sketch:

1. Song artwork, title, artist
2. "Shared by @username"
3. Primary button: Save to Apple Music
4. Secondary text: saving this song credits the person who shared it

### Activity feed

A qualifying save must also appear in the sharer's Activity feed. The discovery event and profile badge are not enough by themselves.

When a recipient saves a shared song:

1. Write `users/{sharerUserId}/discoveryEvents/{eventId}`
2. Increment `discoveryCount`
3. Create `users/{sharerUserId}/activity/{activityId}` for the sharer

The Activity copy should read like:

> alex saved a song you shared
> Moonlight

Tapping the row opens the saver's profile, matching the existing Activity rows that already navigate to `UserProfileView`.

#### Activity item data model

The current Activity feed lives at `users/{userId}/activity/{eventId}` and today supports `friendRequestAccepted` and `newFollower`. Discovery saves should use that same collection and listener, with a new type.

Add:

- `ActivityEventType.sharedSongSaved` = `sharedSongSaved`

Activity document fields:

- `type`: `sharedSongSaved`
- `actorUserId`: recipient user ID
- `timestamp`: save time
- `isRead`: false
- `songId`
- `songTitle`
- `songArtist`
- `shareId`
- `discoveryEventId`

`summaryText` for this type:

> {actorUsername} saved a song you shared

The song title should appear as a second line under the summary, not replace it.

Use the same uniqueness key as the discovery event where practical, for example `sharedSongSaved_{recipientUserId}_{songId}`, so a repeated save does not create a second Activity row.

#### How it ties into the existing feed

- `ActivityManager` already listens to `users/{uid}/activity` and renders unread items in bold.
- The Activity tab already has a Recent Activity section. Discovery saves belong there, mixed by timestamp with friend-request and follower events.
- Friend Requests stay in their own section. A discovery save is not a friend request.
- The existing Activity row already opens the actor's profile. Reuse that for the saver.
- Mark the item read when the sharer opens it, same as other Activity events.
- If the saver later deletes their account, keep the discovery count, but the Activity row can fall back to "Someone saved a song you shared" if the profile can no longer load.

#### Activity UI treatment

```
Recent Activity
[avatar]  alex saved a song you shared
          Moonlight
          2 min ago
```

- Same row layout as current Activity items: avatar, summary, relative time
- Song title in secondary text under the summary
- Unread rows stay semibold until opened
- Optional later: a small music-note accessory, without changing the rest of the Activity list
- Do not put discovery saves on the public profile activity, because MusicMedia has no public activity timeline today

### Out of scope until this plan is started

- Share buttons on song rows
- Universal links or custom share URLs
- MusicKit library-add calls
- Discovery event writes
- Profile discovery badge
- Activity items for shared-song saves

This feature should wait until MusicKit library access and the paid Apple Developer team are in place.
