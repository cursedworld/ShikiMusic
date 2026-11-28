#ifndef SHIKI_LOUDNESS_H
#define SHIKI_LOUDNESS_H

#include <stddef.h>

#if defined(_WIN32)
typedef wchar_t shiki_path_char;
#if defined(SHIKI_LOUDNESS_BUILD)
#define SHIKI_LOUDNESS_API __declspec(dllexport)
#else
#define SHIKI_LOUDNESS_API
#endif
#else
typedef char shiki_path_char;
#define SHIKI_LOUDNESS_API __attribute__((visibility("default")))
#endif

SHIKI_LOUDNESS_API void *shiki_loudness_open(const shiki_path_char *path);
/* -1 = unavailable, [0, 999] = progress in permille, 1000 = complete. */
SHIKI_LOUDNESS_API int shiki_loudness_step(void *handle);
SHIKI_LOUDNESS_API double shiki_loudness_result(const void *handle);
SHIKI_LOUDNESS_API void shiki_loudness_close(void *handle);

#endif
