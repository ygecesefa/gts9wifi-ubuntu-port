// SPDX-License-Identifier: MIT
//
// LD_PRELOAD shim for Samsung's spdaemon wakelock calls on Ubuntu.
//
// spdaemon links libhardware_legacy.so solely for acquire_wake_lock() and
// release_wake_lock().  On newer Samsung Android builds (e.g. X710XXS6FZL2),
// libhardware_legacy's AIDL wake-lock path calls libbinder's
// defaultServiceManager() -> ProcessState::getContextObject() ->
// android::base::WaitForProperty("servicemanager.ready", "true").  Without
// Android's /dev/__properties__, bionic's __system_property_wait() returns
// immediately without blocking, so WaitForProperty() spins forever at 100% of
// the prime CPU core calling clock_gettime() through the vDSO -- preventing
// spdaemon from ever booting the SPSS while holding CPU7 at 2.96 GHz, DDR at
// 3.7-4.2 GHz, and blocking SoC low-power states.
//
// On Ubuntu, gts9wifi-fingerprint-secure already holds a systemd-inhibit sleep
// lock throughout SPU startup, so Android wakelocks are unnecessary.
#define EXPORT __attribute__((visibility("default")))

EXPORT int acquire_wake_lock(int lock, const char *id)
{
	(void)lock;
	(void)id;
	return 0;
}

EXPORT int release_wake_lock(const char *id)
{
	(void)id;
	return 0;
}
