import 'package:media_kit/media_kit.dart';

/// Keep the engine's routing ID separate from the label shown to the user.
String videoAudioDeviceLabel(AudioDevice device) {
  if (device.name == 'auto') return '系统默认设备';
  final description = device.description.trim();
  if (description.isNotEmpty && description != device.name) return description;
  return '未命名音频设备';
}

List<AudioDevice> videoAudioDeviceOptions(Iterable<AudioDevice> devices) {
  final ids = {'', 'auto'};
  return [
    AudioDevice.auto(),
    for (final device in devices)
      if (ids.add(device.name.trim())) device,
  ];
}
