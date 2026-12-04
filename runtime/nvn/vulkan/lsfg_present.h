// LAS-specific whole-frame LSFG glue (MIT); the optional lsfg/ core is GPL-3.0-or-later.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool fg_any_enabled(void);
void fg_update_refresh(void);
void fg_reset_history(void);
bool lsfg_enabled(void);
bool lsfg_built(void);
void lsfg_status_text(char *out, size_t size);
void lsfg_dll_imported(void);
void lsfg_reset_history(void);  // render thread, or after the render queue is drained
int lsfg_prepare(TexBackend *image, uint64_t frame, uint64_t surface, double *hold, TexBackend **output);
void lsfg_frame_presented(void);
uint64_t lsfg_presented_frames(void);
