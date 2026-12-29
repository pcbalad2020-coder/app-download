import Flutter
import AVFoundation
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var playbackChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "download/background_playback",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    playbackChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "playbackStart":
        do {
          try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
          try AVAudioSession.sharedInstance().setActive(true)
          result(true)
        } catch {
          result(FlutterError(code: "audio_session", message: error.localizedDescription, details: nil))
        }
      case "playbackUpdate":
        self?.updateNowPlaying(call.arguments as? [String: Any])
        result(true)
      case "playbackStop":
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    configureRemoteCommands()
  }

  private func updateNowPlaying(_ values: [String: Any]?) {
    guard let values = values else { return }
    let duration = (values["durationMs"] as? NSNumber)?.doubleValue ?? 0
    let position = (values["positionMs"] as? NSNumber)?.doubleValue ?? 0
    let isPlaying = values["isPlaying"] as? Bool ?? false
    let title = values["title"] as? String ?? "KM2 MUSIC"
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyPlaybackDuration: duration / 1000,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
    ]
  }

  private func configureRemoteCommands() {
    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.isEnabled = true
    commands.pauseCommand.isEnabled = true
    commands.togglePlayPauseCommand.isEnabled = true
    commands.previousTrackCommand.isEnabled = true
    commands.nextTrackCommand.isEnabled = true
    commands.changePlaybackPositionCommand.isEnabled = true

    commands.playCommand.addTarget { [weak self] _ in
      self?.sendPlaybackAction("play")
      return .success
    }
    commands.pauseCommand.addTarget { [weak self] _ in
      self?.sendPlaybackAction("pause")
      return .success
    }
    commands.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.sendPlaybackAction("toggle")
      return .success
    }
    commands.previousTrackCommand.addTarget { [weak self] _ in
      self?.sendPlaybackAction("previous")
      return .success
    }
    commands.nextTrackCommand.addTarget { [weak self] _ in
      self?.sendPlaybackAction("next")
      return .success
    }
    commands.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      self?.sendPlaybackAction("seekTo", arguments: ["positionMs": Int64(event.positionTime * 1000)])
      return .success
    }
  }

  private func sendPlaybackAction(_ action: String, arguments: [String: Any]? = nil) {
    if let arguments = arguments {
      playbackChannel?.invokeMethod("remoteAction", arguments: ["action": action].merging(arguments) { _, new in new })
    } else {
      playbackChannel?.invokeMethod("remoteAction", arguments: action)
    }
  }
}
