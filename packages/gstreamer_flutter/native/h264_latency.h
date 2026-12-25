#pragma once

#ifndef GST_USE_UNSTABLE_API
#define GST_USE_UNSTABLE_API
#endif
#include <gst/codecparsers/gsth264parser.h>

namespace streaming {

inline bool LiveH264Buffering(GstH264NalUnit* unit, guint expected) {
  GstH264SPS sps{};
  const auto& vui = sps.vui_parameters;
  const bool matches =
      gst_h264_parse_sps(unit, &sps) == GST_H264_PARSER_OK &&
      (sps.profile_idc == GST_H264_PROFILE_BASELINE ||
       sps.profile_idc == GST_H264_PROFILE_MAIN ||
       sps.profile_idc == GST_H264_PROFILE_HIGH) &&
      sps.frame_mbs_only_flag && sps.num_ref_frames <= 1 &&
      sps.vui_parameters_present_flag && vui.bitstream_restriction_flag &&
      vui.num_reorder_frames == 0 && vui.max_dec_frame_buffering == expected;
  gst_h264_sps_clear(&sps);
  return matches;
}

// Return a single unambiguous SPS before the first slice header. Stop at
// that header so normal delta frames never have to scan the coded picture.
inline bool FindLiveH264Sps(GstH264NalParser* parser, guint8* bytes,
                            guint size, GstH264NalUnit* candidate) {
  guint offset = 0;
  for (int headers = 0; headers < 16 && size - offset >= 4; ++headers) {
    GstH264NalUnit unit{};
    if (gst_h264_parser_identify_nalu_unchecked(parser, bytes, offset, size,
                                                &unit) != GST_H264_PARSER_OK) {
      return false;
    }
    if (unit.offset >= size || (bytes[unit.offset] & 0x80)) return false;
    if (unit.type == GST_H264_NAL_SLICE || unit.type == GST_H264_NAL_SLICE_IDR) {
      return unit.size > unit.header_bytes && candidate->size > 0;
    }
    if (unit.type != GST_H264_NAL_SPS && unit.type != GST_H264_NAL_SEI &&
        unit.type != GST_H264_NAL_AU_DELIMITER && unit.type != GST_H264_NAL_PPS) {
      return false;
    }
    if (gst_h264_parser_identify_nalu(parser, bytes, offset, size, &unit) !=
            GST_H264_PARSER_OK ||
        unit.offset >= size || unit.size > size - unit.offset) {
      return false;
    }
    offset = unit.offset + unit.size;
    if (unit.type == GST_H264_NAL_SPS) {
      if (candidate->size || unit.size < 3 || !unit.ref_idc) return false;
      *candidate = unit;
    }
  }
  return false;
}

// GstH264Decoder skips its low-latency output check when its decoded picture
// buffer is full. A one-picture buffer can therefore hold a page until the
// next input. Give a zero-reorder stream one spare slot in our private copy.
// Keep the reference count, slice data, timing and color information intact.
inline bool AllowLiveH264Output(GstH264NalParser* parser, guint8* bytes,
                               guint size) {
  GstH264NalUnit unit{};
  if (!FindLiveH264Sps(parser, bytes, size, &unit) ||
      !LiveH264Buffering(&unit, 1)) {
    return false;
  }
  // The last two restriction fields and the RBSP stop bit are 1|010|1
  // for reorder=0, buffering=1. The code for 2 is 011, the same length.
  // The last bit can straddle a byte boundary with the stop bit.
  const guint end = unit.offset + unit.size;
  const guint tail = (bytes[end - 2] << 8) | bytes[end - 1];
  guint padding = 0;
  while (padding < 8 && !(tail & (1u << padding))) ++padding;
  if (padding == 8 || ((tail >> padding) & 31u) != 0b10101) return false;
  const guint bit = padding + 1;
  auto& byte = bytes[end - 1 - bit / 8];
  const auto original = byte;
  byte |= static_cast<guint8>(1u << (bit % 8));
  if (LiveH264Buffering(&unit, 2)) return true;
  byte = original;
  return false;
}

}  // namespace streaming
