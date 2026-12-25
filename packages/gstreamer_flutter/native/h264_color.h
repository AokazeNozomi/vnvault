#pragma once

#ifndef GST_USE_UNSTABLE_API
#define GST_USE_UNSTABLE_API
#endif
#include <gst/codecparsers/gsth264parser.h>
#include <gst/video/video.h>

namespace streaming {

// Inspect the sequence headers only when caps change. A missing, malformed or
// conflicting signal must leave the decoder's range selection untouched.
inline GstVideoColorRange H264Range(GstBuffer* config) {
  GstMapInfo map{};
  if (!config || !gst_buffer_map(config, &map, GST_MAP_READ)) {
    return GST_VIDEO_COLOR_RANGE_UNKNOWN;
  }
  GstH264NalParser* parser = gst_h264_nal_parser_new();
  GstH264DecoderConfigRecord* record = nullptr;
  auto range = GST_VIDEO_COLOR_RANGE_UNKNOWN;
  const bool parsed = gst_h264_parser_parse_decoder_config_record(
                          parser, map.data, map.size, &record) == GST_H264_PARSER_OK &&
                      record && record->sps;
  for (guint i = 0; parsed && i < record->sps->len; ++i) {
    auto& nalu = g_array_index(record->sps, GstH264NalUnit, i);
    GstH264SPS sps{};
    auto current = GST_VIDEO_COLOR_RANGE_UNKNOWN;
    if (nalu.type == GST_H264_NAL_SPS &&
        gst_h264_parse_sps(&nalu, &sps) == GST_H264_PARSER_OK &&
        sps.vui_parameters_present_flag &&
        sps.vui_parameters.video_signal_type_present_flag) {
      current = sps.vui_parameters.video_full_range_flag
                    ? GST_VIDEO_COLOR_RANGE_0_255
                    : GST_VIDEO_COLOR_RANGE_16_235;
    }
    gst_h264_sps_clear(&sps);
    if (current == GST_VIDEO_COLOR_RANGE_UNKNOWN || (i && current != range)) {
      range = GST_VIDEO_COLOR_RANGE_UNKNOWN;
      break;
    }
    range = current;
  }
  if (record) gst_h264_decoder_config_record_free(record);
  gst_h264_nal_parser_free(parser);
  gst_buffer_unmap(config, &map);
  return range;
}

// h264parse can report a valid color matrix with an unknown range (0:4:0:0)
// or omit colorimetry despite an explicit range in the SPS. VA and D3D11
// propagate this to NV12. Preserve any valid range already negotiated.
inline GstPadProbeReturn RestoreH264Range(GstPad*, GstPadProbeInfo* info, gpointer) {
  GstEvent* event = GST_PAD_PROBE_INFO_EVENT(info);
  if (GST_EVENT_TYPE(event) != GST_EVENT_CAPS) return GST_PAD_PROBE_OK;
  GstCaps* caps = nullptr;
  gst_event_parse_caps(event, &caps);
  if (!gst_caps_is_fixed(caps)) return GST_PAD_PROBE_OK;
  const auto* encoded = gst_caps_get_structure(caps, 0);
  const char* text = gst_structure_get_string(encoded, "colorimetry");
  const auto* data = gst_structure_get_value(encoded, "codec_data");
  GstVideoColorimetry color{};
  if ((text && !gst_video_colorimetry_from_string(&color, text)) ||
      color.range != GST_VIDEO_COLOR_RANGE_UNKNOWN ||
      !data || !GST_VALUE_HOLDS_BUFFER(data)) {
    return GST_PAD_PROBE_OK;
  }
  color.range = H264Range(gst_value_get_buffer(data));
  if (color.range == GST_VIDEO_COLOR_RANGE_UNKNOWN) return GST_PAD_PROBE_OK;
  if (color.matrix == GST_VIDEO_COLOR_MATRIX_UNKNOWN) {
    // videoconvert ignores a range without a YUV matrix and defaults to
    // limited. Retain its normal resolution-based matrix for full range.
    int width = 0, height = 0;
    GstVideoInfo defaults{};
    if (color.range != GST_VIDEO_COLOR_RANGE_0_255 ||
        !gst_structure_get_int(encoded, "width", &width) ||
        !gst_structure_get_int(encoded, "height", &height) ||
        width <= 0 || height <= 0 || width > 4096 || height > 4096 ||
        !gst_video_info_set_format(&defaults, GST_VIDEO_FORMAT_NV12, width, height)) {
      return GST_PAD_PROBE_OK;
    }
    color.matrix = defaults.colorimetry.matrix;
  }
  char* value = gst_video_colorimetry_to_string(&color);
  GstCaps* corrected = gst_caps_copy(caps);
  gst_caps_set_simple(corrected, "colorimetry", G_TYPE_STRING, value, nullptr);
  g_free(value);
  GstEvent* replacement = gst_event_new_caps(corrected);
  gst_caps_unref(corrected);
  gst_event_set_seqnum(replacement, gst_event_get_seqnum(event));
  GST_PAD_PROBE_INFO_DATA(info) = replacement;
  gst_event_unref(event);
  return GST_PAD_PROBE_OK;
}

}  // namespace streaming
