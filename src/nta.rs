//! NTA Remote build variants (NTA modification, see NTA-MODIFICATIONS.md).
//!
//! One code base builds three apps. The variant is chosen at compile time with the
//! `NTA_VARIANT` environment variable (`host`, `quick-support` or `viewer`; checked by
//! build.rs). Each variant embeds its settings from `nta/variants/<variant>.json`, in the
//! same format as RustDesk's custom-client config, and applies them through the same code
//! path (`common::apply_custom_client`). The only difference from a stock custom client is
//! that the settings are compiled into the binary instead of being read from a signed
//! `custom.txt` next to it, so they cannot be removed or replaced on the machine.
//!
//! Without `NTA_VARIANT` the build is plain RustDesk and nothing here has any effect.

use hbb_common::{config, log};
use serde_json::Value;
use std::collections::HashMap;

/// The variant this binary was built as, if any.
pub const VARIANT: Option<&str> = option_env!("NTA_VARIANT");

pub const HOST_JSON: &str = include_str!("../nta/variants/host.json");
pub const QUICK_SUPPORT_JSON: &str = include_str!("../nta/variants/quick-support.json");
pub const VIEWER_JSON: &str = include_str!("../nta/variants/viewer.json");

/// Top-level key of the embedded config with the name shown to people
/// ("NTA Remote Host"). `app-name` itself has no spaces: it also names the Windows
/// service, the install folder, the executable, the IPC channels and the URI scheme.
pub const KEY_DISPLAY_NAME: &str = "nta-display-name";
pub const KEY_VARIANT: &str = "nta-variant";

/// Embedded settings for a variant name, `None` for an unknown name.
pub fn config_for(variant: &str) -> Option<&'static str> {
    match variant {
        "host" => Some(HOST_JSON),
        "quick-support" => Some(QUICK_SUPPORT_JSON),
        "viewer" => Some(VIEWER_JSON),
        _ => None,
    }
}

/// True when this binary is one of the NTA apps.
#[inline]
pub fn is_nta_build() -> bool {
    VARIANT.is_some()
}

/// Parse an embedded config and apply it like a custom client config.
pub fn apply_json(json: &str) -> bool {
    match serde_json::from_str::<HashMap<String, Value>>(json) {
        Ok(data) => {
            crate::common::apply_custom_client(data);
            true
        }
        Err(err) => {
            log::error!("Invalid embedded NTA settings: {err}");
            false
        }
    }
}

/// Apply this build's embedded settings. Returns false for a plain RustDesk build, so the
/// caller goes on to the stock custom-client handling.
pub fn apply_embedded() -> bool {
    match VARIANT.and_then(config_for) {
        Some(json) => apply_json(json),
        None => false,
    }
}

/// The NTA build number (the GitHub Actions run that built this app), or "dev".
pub fn build_number() -> &'static str {
    option_env!("NTA_BUILD").unwrap_or("dev")
}

/// The NTA version people see, "V0.40.0" ("dev" for local builds).
pub fn version() -> String {
    match option_env!("NTA_VERSION") {
        Some(v) if !v.is_empty() => format!("V{v}"),
        _ => "dev".to_owned(),
    }
}

/// Adds the NTA app's variant and build number to the system info hosts send the manager.
pub fn add_sysinfo(v: &mut Value) {
    if let Some(variant) = VARIANT {
        v["nta_variant"] = Value::from(variant);
        v["nta_build"] = Value::from(build_number());
        v["nta_version"] = Value::from(version());
    }
}

/// Texts where swapping "RustDesk" for this app's own name would misdirect or say too little.
pub fn override_text(name: &str) -> Option<String> {
    if !is_nta_build() {
        return None;
    }
    match name {
        // The password asked for here belongs to the remote computer, not to this app.
        "verify_rustdesk_password_tip" => Some("Enter this computer's password".to_owned()),
        "outgoing_only_desk_tip" => Some(format!(
            "{} · build {}\nConnect to the computers you manage in NTA Remote.",
            display_name().unwrap_or_else(|| config::APP_NAME.read().unwrap().clone()),
            build_number()
        )),
        _ => None,
    }
}

/// The name to show people, e.g. "NTA Remote Host". `None` for a plain RustDesk build.
pub fn display_name() -> Option<String> {
    if !is_nta_build() {
        return None;
    }
    config::HARD_SETTINGS
        .read()
        .unwrap()
        .get(KEY_DISPLAY_NAME)
        .filter(|s| !s.is_empty())
        .cloned()
}

/// Config option (synced from the service to the app window) with the name this computer has in
/// NTA Remote. Set from the manager's heartbeat reply; empty until a name is set there.
pub const KEY_NTA_NAME: &str = "nta-name";

/// The signed message for `/api/nta/host-password`: "nta-host-password\0<id>\0<password>\0<timestamp>".
pub fn host_password_signed_msg(id: &str, password: &str, timestamp: &str) -> Vec<u8> {
    let mut msg = Vec::with_capacity(18 + id.len() + password.len() + timestamp.len() + 2);
    msg.extend_from_slice(b"nta-host-password\0");
    msg.extend_from_slice(id.as_bytes());
    msg.push(0);
    msg.extend_from_slice(password.as_bytes());
    msg.push(0);
    msg.extend_from_slice(timestamp.as_bytes());
    msg
}



/// NTA: NTA Remote Viewer connects through the relay unless the computer's own "Always connect via
/// relay" choice says otherwise, or the Viewer's setting "Try a direct connection first" is on.
/// Relay connects instantly; trying direct first can take a few seconds before falling back.
pub fn default_relay() -> bool {
    VARIANT == Some("viewer") && config::LocalConfig::get_option("nta-direct-first") != "Y"
}
