#ifndef MEDIA_REMOTE_BRIDGE_H
#define MEDIA_REMOTE_BRIDGE_H

// Loaded by /usr/bin/perl (which is entitled to read Now Playing on macOS 15.4 and later)
// and called through Perl's DynaLoader. Perl passes two pointer arguments to every
// XSUB; these functions ignore them.

/// Prints one JSON line on stdout each time Now Playing changes, then runs forever.
void notchbridge_stream(void *interpreter, void *cv);

/// Sends one command and returns. Reads NOTCHBRIDGE_COMMAND (play, pause, toggle,
/// next, previous, seek) and, for seek, NOTCHBRIDGE_SEEK (seconds) from the environment.
void notchbridge_command(void *interpreter, void *cv);

#endif
