#include "player.h"
#include "h264_color.h"
#include "h264_latency.h"

#include <chrono>
#include <fstream>
#include <iostream>
#include <thread>

namespace {
using Bytes = std::vector<uint8_t>;
using namespace std::chrono_literals;

// The bundled high-profile stream signals one reference, no reordering and
// one DPB slot. Check the exact output, including everything after the SPS.
bool CheckLiveHeaders(const Bytes& packet, const Bytes& no_vui) {
  auto* parser = gst_h264_nal_parser_new();
  auto check = [parser](Bytes input, const Bytes& expected, const char* name) {
    const bool change = input != expected;
    const bool changed = streaming::AllowLiveH264Output(
        parser, input.data(), static_cast<guint>(input.size()));
    if (changed != change || input != expected) {
      std::cerr << "Unexpected H.264 header change for " << name << '\n';
      return false;
    }
    return true;
  };

  auto widened = packet;
  widened[31] = 0xcb;
  bool ok = check(packet, widened, "one slot") &&
            check(widened, widened, "two slots") &&
            check(no_vui, no_vui, "no restriction");
  Bytes prefix{0, 0, 1, 9, 0xf0};
  auto delimited = prefix, expected = prefix;
  delimited.insert(delimited.end(), packet.begin() + 1, packet.end());
  expected.insert(expected.end(), widened.begin() + 1, widened.end());
  ok &= check(delimited, expected, "delimiter and three-byte prefix");

  auto reordered = packet;
  reordered[31] = 0xc4;
  reordered[32] = 0xa0;  // 010|010|1: one reorder frame, one slot
  ok &= check(reordered, reordered, "reordering");
  auto forbidden = packet;
  forbidden[4] |= 0x80;
  ok &= check(forbidden, forbidden, "forbidden header bit");
  auto extra = packet;
  extra.insert(extra.begin() + 33, 0xa8);  // fake suffix after the stop bit
  ok &= check(extra, extra, "unexpected trailing syntax");
  auto duplicated = packet;
  duplicated.insert(duplicated.begin(), packet.begin(), packet.begin() + 33);
  ok &= check(duplicated, duplicated, "multiple parameter sets");
  auto after_slice = packet;
  after_slice.insert(after_slice.begin(), {0, 0, 1, 0x41, 0xe0});
  ok &= check(after_slice, after_slice, "parameter set after a slice");
  for (size_t n = 0; n <= 41; ++n) {
    Bytes partial(packet.begin(), packet.begin() + n);
    ok &= check(partial, partial, "truncated header");
  }
  gst_h264_nal_parser_free(parser);
  return ok;
}

// Recreate the AVC configuration from the fixture's SPS and PPS. This runs
// the decoder pad probe on CI hosts without a GPU or a video driver.
Bytes CodecConfig(const Bytes& packet, uint8_t sps_size, const Bytes* second = nullptr) {
  Bytes config{1, packet[5], packet[6], packet[7], 0xff, 0xe1, 0, sps_size};
  config.insert(config.end(), packet.begin() + 4, packet.begin() + 4 + sps_size);
  if (second) {
    config[5] = 0xe2;
    config.insert(config.end(), {0, sps_size});
    config.insert(config.end(), second->begin() + 4, second->begin() + 4 + sps_size);
  }
  config.insert(config.end(), {1, 0, 4, 0x68, 0xef, 0x0f, 0xcb});
  return config;
}

bool CheckCaps(const Bytes& config, const char* input, const char* expected) {
  auto* buffer = gst_buffer_new_allocate(nullptr, config.size(), nullptr);
  gst_buffer_fill(buffer, 0, config.data(), config.size());
  auto* caps = gst_caps_new_simple("video/x-h264", "stream-format", G_TYPE_STRING,
                                   "avc", "width", G_TYPE_INT, 1280, "height",
                                   G_TYPE_INT, 800, "codec_data", GST_TYPE_BUFFER,
                                   buffer, nullptr);
  if (input) gst_caps_set_simple(caps, "colorimetry", G_TYPE_STRING, input, nullptr);
  gst_buffer_unref(buffer);
  GstPadProbeInfo info{};
  info.type = GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM;
  info.data = gst_event_new_caps(caps);
  gst_caps_unref(caps);
  streaming::RestoreH264Range(nullptr, &info, nullptr);
  auto* event = GST_PAD_PROBE_INFO_EVENT(&info);
  gst_event_parse_caps(event, &caps);
  const char* actual = gst_structure_get_string(gst_caps_get_structure(caps, 0),
                                                "colorimetry");
  const bool ok = g_strcmp0(actual, expected) == 0;
  if (!ok) {
    std::cerr << "Expected colorimetry " << (expected ? expected : "none") << ", got "
              << (actual ? actual : "none") << '\n';
  }
  gst_event_unref(event);
  return ok;
}

// These positions are well inside the black and white patches of bars.h264.
// Check the mapped RGBA frame that the texture consumes, including all three
// color channels. The YUV conversion can differ by a few rounding levels.
bool Check(const Bytes& packet, bool software, const char* name, bool full) {
  streaming::Player player;
  const auto error = player.Start(false, software, [] {});
  if (!error.empty()) {
    std::cerr << "Could not start " << name << ": " << error << '\n';
    return false;
  }

  // An explicit one-slot, zero-reorder stream must present its first page
  // without any follow-up input. Unspecified VUI can still need more data.
  const bool single = std::string(name) != "unspecified";
  const auto original = packet;
  bool sent = false;
  std::shared_ptr<const streaming::Frame> frame;
  const auto deadline = std::chrono::steady_clock::now() + 5s;
  while (!frame && std::chrono::steady_clock::now() < deadline) {
    if (!sent || !single) {
      if (player.Push(false, packet.data(), static_cast<int>(packet.size()), -1) < 0) {
        break;
      }
      sent = true;
    }
    std::this_thread::sleep_for(40ms);
    frame = player.Latest();
  }
  if (!frame || packet != original || (single && player.frame_count() != 1) ||
      frame->width != 1280 || frame->height != 800 ||
      !player.Error().empty()) {
    std::cerr << player.decoder() << " " << name << " failed to decode\n";
    return false;
  }
  const auto* black = frame->pixels + (725 * 1280 + 740) * 4;
  const auto* white = frame->pixels + (725 * 1280 + 320) * 4;
  std::cout << player.decoder() << " " << name
            << " black=" << static_cast<int>(black[1])
            << " white=" << static_cast<int>(white[1]) << '\n';
  for (int i = 0; i < 3; ++i) {
    if (full) {
      if (black[i] < 14 || black[i] > 18 || white[i] < 233 || white[i] > 237) {
        return false;
      }
    } else if (black[i] > 4 || white[i] < 250) {
      return false;
    }
  }
  return true;
}
}  // namespace

int main(int argc, char** argv) {
  const std::string mode = argc == 3 ? argv[2] : "";
  if (argc < 2 || argc > 3 ||
      (!mode.empty() && mode != "--software-only" && mode != "--hardware-only")) {
    std::cerr << "Usage: gstreamer_color_test bars.h264 [--software-only|--hardware-only]\n";
    return 2;
  }

  std::ifstream input(argv[1], std::ios::binary);
  Bytes limited(1556);
  input.read(reinterpret_cast<char*>(limited.data()),
             static_cast<std::streamsize>(limited.size()));
  if (!input || input.peek() != std::char_traits<char>::eof() ||
      limited[4] != 0x67 || limited[13] != 0xd8 || limited[15] != 0x50 ||
      limited[31] != 0xca || limited[32] != 0x80 || limited[36] != 1 ||
      limited[37] != 0x68) {
    std::cerr << "Expected the bundled bars.h264 SPS and PPS layout\n";
    return 2;
  }
  // Change only the SPS metadata in memory. The coded luma levels remain
  // 16 and 235. Full range preserves them, limited range expands them.
  auto full = limited;
  full[15] |= 0x20;  // video_full_range_flag
  auto limited_no_matrix = limited;
  // Clear colour_description_present_flag and remove the three color bytes.
  limited_no_matrix[15] = 0x44;
  limited_no_matrix.erase(limited_no_matrix.begin() + 16,
                          limited_no_matrix.begin() + 19);
  auto full_no_matrix = limited_no_matrix;
  full_no_matrix[15] |= 0x20;
  auto unspecified = limited;
  // Clear vui_parameters_present_flag at bit 75 and add rbsp_stop_one_bit.
  // The next start code begins at byte 33 in this fixture.
  unspecified[13] = 0xc8;
  unspecified.erase(unspecified.begin() + 14, unspecified.begin() + 33);

  if (!gst_init_check(nullptr, nullptr, nullptr)) return 1;
  const auto limited_config = CodecConfig(limited, 29);
  bool ok = CheckLiveHeaders(limited, unspecified) &&
            CheckCaps(limited_config, "0:4:0:0", "2:4:0:0") &&
            CheckCaps(limited_config, "0:3:0:0", "2:3:0:0") &&
            CheckCaps(limited_config, "1:4:0:0", "1:4:0:0") &&
            CheckCaps(CodecConfig(full, 29), "0:4:0:0", "1:4:0:0") &&
            CheckCaps(CodecConfig(full_no_matrix, 26), nullptr, "1:3:0:0") &&
            CheckCaps(CodecConfig(limited_no_matrix, 26), nullptr, nullptr) &&
            CheckCaps(CodecConfig(unspecified, 10), "0:4:0:0", "0:4:0:0") &&
            CheckCaps(CodecConfig(limited, 29, &full), "0:4:0:0", "0:4:0:0") &&
            CheckCaps({1}, "0:4:0:0", "0:4:0:0");
  for (const bool software : {true, false}) {
    if ((software && mode == "--hardware-only") ||
        (!software && mode == "--software-only")) {
      continue;
    }
    if (!Check(limited, software, "limited", false)) ok = false;
    if (!Check(full, software, "full", true)) ok = false;
    if (!Check(limited_no_matrix, software, "limited-no-matrix", false)) ok = false;
    if (!Check(full_no_matrix, software, "full-no-matrix", true)) ok = false;
    if (!Check(unspecified, software, "unspecified", false)) ok = false;
  }
  return ok ? 0 : 1;
}
