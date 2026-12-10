// Requests to community sites run by volunteers (pricegun.loathers.net,
// museum.loathers.net). Sacha's rule (2026-11-30): few requests, throttled,
// cached. Two things KoLmafia would otherwise do on its own:
// - space: each site's requests wait until a second after its last one
//   (spacingKey, a preference, so the scripts of one KoLmafia session share it);
// - no retries: KoLmafia retries a 502 four more times over about 15 s while
//   retryFailedNetworkRequests is on, multiplying traffic just when a site
//   struggles. The setting is off for the request only. It is global (every
//   character) and saved at once, so the old value is first written to a data
//   file every character shares (smm-external.txt): if a crash interrupts the
//   request, the next request from any character restores it.
// While the setting is off, KoLmafia's other requests (relay browser, chat) do
// not retry either; the window is one request long. Not covered: two KoLmafia
// processes at once, where one clears the file while the other's request is
// in flight and that one then crashes (the setting can stay off until changed
// by hand).
since r26249;

string kSmmExternalRetryKey = "retryFailedNetworkRequests";
string smmExternalFileOverride; // test seam: another file for the saved value

string smmExternalFile() { return smmExternalFileOverride != "" ? smmExternalFileOverride : "smm-external.txt"; }

// The retry value saved before a request; "" when no request is in flight.
string smmExternalSaved() {
	string [string] saved;
	file_to_map(smmExternalFile(), saved);
	return saved["retry"];
}

void smmExternalSave(string value) {
	string [string] saved;
	if (value != "") saved["retry"] = value;
	map_to_file(saved, smmExternalFile());
}

// Puts KoLmafia's retry setting back if a crash left it switched off.
void smmExternalRecover() {
	string saved = smmExternalSaved();
	if (saved == "") return;
	if (get_property(kSmmExternalRetryKey) != saved) set_property(kSmmExternalRetryKey, saved);
	smmExternalSave("");
}

// Whether a request must switch retries off (and save and restore the old
// value): not when they are off already.
boolean smmExternalToggles(string retry) { return retry != "false"; }

string smmExternalVisit(string url, string spacingKey) {
	smmExternalRecover();
	int last = get_property(spacingKey).to_int();
	if (last > 0 && now_to_int() - last < 1000) waitq(1);
	string retry = get_property(kSmmExternalRetryKey);
	boolean toggle = smmExternalToggles(retry);
	try {
		if (toggle) {
			smmExternalSave(retry);
			set_property(kSmmExternalRetryKey, "false");
		}
		return visit_url(url, false, false);
	} finally {
		if (toggle) {
			set_property(kSmmExternalRetryKey, retry);
			smmExternalSave("");
		}
		set_property(spacingKey, now_to_int().to_string());
	}
}
