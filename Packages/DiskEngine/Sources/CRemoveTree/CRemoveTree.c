#include "CRemoveTree.h"
#include <errno.h>
#include <removefile.h>

static int note_removal(removefile_state_t state, const char *path, void *context) {
    (void)state;
    (void)path;
    *(int *)context = 1;
    return REMOVEFILE_PROCEED;
}

int dl_remove_tree(const char *path, int *removed_some) {
    *removed_some = 0;
    removefile_state_t state = removefile_state_alloc();
    if (state == NULL) {
        return ENOMEM;
    }
    removefile_state_set(state, REMOVEFILE_STATE_STATUS_CALLBACK, (const void *)note_removal);
    removefile_state_set(state, REMOVEFILE_STATE_STATUS_CONTEXT, removed_some);
    int result = removefile(path, state, REMOVEFILE_RECURSIVE) == 0 ? 0 : errno;
    removefile_state_free(state);
    return result;
}
