#ifndef AEGIS_STACKS_H
#define AEGIS_STACKS_H

#include <stdint.h>

/// The return addresses of another thread of this process, innermost
/// first: at most `room` of them into `frames`. Returns how many, 0 when
/// the thread could not be read (or is the caller's own).
///
/// The thread is held still while it is read and let go before this
/// returns. Nothing in between allocates, takes a lock or calls into a
/// language runtime: the thread held may itself be holding any of those.
/// That is why this is C.
int aegis_thread_frames(uint32_t thread, uintptr_t *frames, int room);

#endif
