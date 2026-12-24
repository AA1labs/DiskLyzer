#ifndef CREMOVETREE_H
#define CREMOVETREE_H

/// Deletes `path` and everything below it with removefile(3). Links are not followed and
/// mounted volumes are not entered. Returns 0, or the error number. `removed_some` is set
/// to 1 if anything was deleted, even when the call failed later.
int dl_remove_tree(const char *path, int *removed_some);

#endif
