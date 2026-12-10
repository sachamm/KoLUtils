// Requests to community sites run by volunteers (pricegun.loathers.net,
// museum.loathers.net). Sacha's rule (2026-11-30): few requests, throttled,
// cached. Two things KoLmafia would otherwise do on its own:
// - space: each site's requests wait until a second after its last one
//   (spacingKey, a preference, so scripts in one KoLmafia session share it);
// - no retries: KoLmafia retries a 502 four more times over about 15 s while
//   retryFailedNetworkRequests is on, multiplying traffic just when a site
//   struggles. The setting is off for the request only. It is global and saved
//   at once, so the old value is also kept in smm.external.retrySaved until it
//   is restored: a crash mid-request is repaired by the next request.
since r26249;

string kSmmExternalRetryKey = "retryFailedNetworkRequests";
string kSmmExternalSavedKey = "smm.external.retrySaved";

// Puts KoLmafia's retry setting back if a crash left it switched off.
void smmExternalRecover() {
	string saved = get_property(kSmmExternalSavedKey);
	if (saved == "") return;
	set_property(kSmmExternalRetryKey, saved);
	remove_property(kSmmExternalSavedKey);
}

string smmExternalVisit(string url, string spacingKey) {
	smmExternalRecover();
	int last = get_property(spacingKey).to_int();
	if (last > 0 && now_to_int() - last < 1000) waitq(1);
	string retry = get_property(kSmmExternalRetryKey);
	try {
		set_property(kSmmExternalSavedKey, retry);
		set_property(kSmmExternalRetryKey, "false");
		return visit_url(url, false, false);
	} finally {
		set_property(kSmmExternalRetryKey, retry);
		remove_property(kSmmExternalSavedKey);
		set_property(spacingKey, now_to_int().to_string());
	}
}
