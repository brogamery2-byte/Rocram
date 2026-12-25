#ifndef Rocram_JIT26Protocol_h
#define Rocram_JIT26Protocol_h

#include <stddef.h>

/// The iOS 26 TXM/SPTM universal JIT protocol, as implemented by the
/// `universal.js` script that StikJIT and StikDebug run.
///
/// Call these functions only after a debugger is attached to this process
/// (`P_TRACED`), because a breakpoint without the script attached crashes the
/// process. The script advances past the breakpoint, prepares the RX region,
/// and returns its address in x0.

/// Ask the debug script to prepare an executable region. Pass a region this
/// process mapped with MAP_JIT, or pass NULL to ask the debug server to
/// allocate an RX mapping. Returns the prepared region address, or NULL.
void *rocram_jit26_prepare_region(void *address, size_t length);

/// Tell the debug script to detach. Call after all regions are prepared.
void rocram_jit26_detach(void);

/// Flush the instruction cache for a range of newly written code.
void rocram_clear_icache(void *start, size_t length);

#endif
