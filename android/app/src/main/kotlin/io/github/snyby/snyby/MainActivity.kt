package io.github.snyby.snyby

import com.ryanheise.audioservice.AudioServiceActivity

// AudioServiceActivity (audio_service) keeps the Flutter engine shared with
// the media session, so playback controls outside the app reach the player.
class MainActivity : AudioServiceActivity()
