#ifndef RUNNER_NOW_PLAYING_H_
#define RUNNER_NOW_PLAYING_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// What is playing, in Windows' own media box (the one beside the volume when a media key is
// pressed, and in the notification area's quick settings): the song, audiobook chapter or radio
// station, its cover, play and pause, previous and next. The keyboard's media keys, a headset's
// buttons and a Bluetooth speaker's come through the same way, whether VyseTV is in front or not.
//
// lib/data/playback/now_playing.dart tells it what plays on the "vyse/now_playing" channel
// ("update" with what a phone gets, "clear"), and hears what was pressed there ("play", "pause",
// "next", "previous", "seek" with milliseconds). Windows calls back on its own threads, so a
// press is posted to the window as a message and sent to the app from there.
//
// It is System Media Transport Controls, taken for the window. If Windows won't give them (it
// always should, from Windows 10), nothing is shown and the app plays as before.
class NowPlaying {
 public:
  NowPlaying(flutter::BinaryMessenger* messenger, HWND window);
  ~NowPlaying();

  NowPlaying(const NowPlaying&) = delete;
  NowPlaying& operator=(const NowPlaying&) = delete;

  // The window's message with this id is OnMessage's: [what] is the button Windows named (its
  // own numbers), or kSeek with the place asked for, in milliseconds, in [value].
  static constexpr UINT kMessage = WM_APP + 0x561;
  static constexpr WPARAM kSeek = 100;

  void OnMessage(WPARAM what, LPARAM value);

 private:
  struct Item {
    std::string title, artist, album, art;
  };
  struct Controls;  // (Windows' own types, kept out of this header)

  bool Ready();
  void Update(const flutter::EncodableMap& state);
  void Clear();
  void Send(const char* method, flutter::EncodableValue args = flutter::EncodableValue());

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<Controls> controls_;
  // the queue as last sent (the app sends it only when it changes) and what the box shows now
  std::vector<Item> items_;
  std::string shown_;
  bool showing_ = false;
  bool failed_ = false;
};

#endif  // RUNNER_NOW_PLAYING_H_
