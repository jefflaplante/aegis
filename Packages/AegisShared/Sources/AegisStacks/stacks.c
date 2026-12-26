#include "AegisStacks.h"

#include <TargetConditionals.h>

#if TARGET_OS_WATCH || TARGET_OS_TV

int aegis_thread_frames(uint32_t thread, uintptr_t *frames, int room) {
    (void)thread; (void)frames; (void)room;
    return 0;
}

#else

#include <mach/mach.h>

#if defined(__arm64__)
#define AEGIS_STATE_FLAVOR ARM_THREAD_STATE64
#define AEGIS_STATE_COUNT ARM_THREAD_STATE64_COUNT
typedef arm_thread_state64_t aegis_state_t;
#elif defined(__x86_64__)
#define AEGIS_STATE_FLAVOR x86_THREAD_STATE64
#define AEGIS_STATE_COUNT x86_THREAD_STATE64_COUNT
typedef x86_thread_state64_t aegis_state_t;
#endif

#if defined(__arm64__) || defined(__x86_64__)

// A return address as it was before it was signed (arm64e system code).
static uintptr_t plain(uintptr_t address) {
#if defined(__arm64__)
    return address & 0x0000007fffffffffULL;
#else
    return address;
#endif
}

int aegis_thread_frames(uint32_t thread, uintptr_t *frames, int room) {
    if (room <= 0 || frames == 0) return 0;
    thread_t self = mach_thread_self();
    mach_port_deallocate(mach_task_self(), self);
    if (thread == self) return 0;
    if (thread_suspend(thread) != KERN_SUCCESS) return 0;

    int count = 0;
    aegis_state_t state;
    mach_msg_type_number_t size = AEGIS_STATE_COUNT;
    if (thread_get_state(thread, AEGIS_STATE_FLAVOR, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        uintptr_t frame;
#if defined(__arm64__)
        frames[count++] = plain((uintptr_t)arm_thread_state64_get_pc(state));
        uintptr_t link = plain((uintptr_t)arm_thread_state64_get_lr(state));
        frame = (uintptr_t)arm_thread_state64_get_fp(state);
        // A leaf that has not made its frame yet: its caller is in the
        // link register only.
        if (count < room && link != 0) frames[count++] = link;
#else
        frames[count++] = (uintptr_t)state.__rip;
        frame = (uintptr_t)state.__rbp;
#endif
        // Each frame holds the one before it and the address to return
        // to. Read through the kernel: a pointer that leads nowhere is
        // an error there, not a crash here.
        while (count < room && frame != 0 && (frame & 0x7) == 0) {
            uintptr_t pair[2] = {0, 0};
            vm_size_t got = 0;
            if (vm_read_overwrite(mach_task_self(), frame, sizeof pair, (vm_address_t)pair, &got) != KERN_SUCCESS
                || got != sizeof pair) break;
            uintptr_t back = plain(pair[1]);
            if (back == 0) break;
            if (frames[count - 1] != back) frames[count++] = back;
            // Stacks grow down: the frame before is above this one.
            if (pair[0] <= frame) break;
            frame = pair[0];
        }
    }
    thread_resume(thread);
    return count;
}

#else

int aegis_thread_frames(uint32_t thread, uintptr_t *frames, int room) {
    (void)thread; (void)frames; (void)room;
    return 0;
}

#endif
#endif
