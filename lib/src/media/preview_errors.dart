/// mpv keeps decoding video when it cannot open an audio endpoint.
bool isAudioOutputUnavailable(String message) =>
    message.contains('audio device -> no sound');
