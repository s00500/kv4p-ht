// Non-variadic wrappers around opus_encoder_ctl so ctypes works on arm64 (variadic ABI differs).
#include <opus/opus.h>
int shim_enc_ctl(OpusEncoder *e, int req, int val) { return opus_encoder_ctl(e, req, val); }
