// Appended verbatim to the end of user.js by `upf` (after removals are
// applied), so these always win over Betterfox's defaults.
// One user_pref() per line, e.g.:
// user_pref("browser.startup.homepage", "about:blank");
user_pref("media.peerconnection.enabled", false);
user_pref("network.proxy.failover_direct", false);
user_pref("network.proxy.allow_bypass", false);
user_pref("browser.urlbar.suggest.topsites", false);
user_pref("browser.sessionstore.resume_from_crash", false);
user_pref("browser.safebrowsing.downloads.remote.enabled", false);
user_pref("browser.safebrowsing.downloads.remote.block_potentially_unwanted", false);
user_pref("browser.safebrowsing.downloads.remote.block_uncommon", false);
