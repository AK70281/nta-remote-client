//! Each NTA variant's embedded settings, applied through RustDesk's own custom-client code,
//! must give the behaviour the app relies on. One test, run in order: the settings are
//! process-wide globals.
use hbb_common::config::{self, Config, LocalConfig, UserDefaultConfig};
use nta_verify::nta;

const HOST: &str = "remote.ntechassoc.com";
const API: &str = "https://remote.ntechassoc.com";
const KEY: &str = "ZzGhkPFgZIAZuixhsYzS8fkp1UZGujEDg3WxsJvQPNY=";

fn reset() {
    let maps: [&std::sync::RwLock<std::collections::HashMap<String, String>>; 8] = [
        &config::DEFAULT_SETTINGS,
        &config::OVERWRITE_SETTINGS,
        &config::DEFAULT_DISPLAY_SETTINGS,
        &config::OVERWRITE_DISPLAY_SETTINGS,
        &config::DEFAULT_LOCAL_SETTINGS,
        &config::OVERWRITE_LOCAL_SETTINGS,
        &config::HARD_SETTINGS,
        &config::BUILTIN_SETTINGS,
    ];
    for m in maps {
        m.write().unwrap().clear();
    }
    *config::APP_NAME.write().unwrap() = "RustDesk".to_owned();
}

fn hard(k: &str) -> String {
    config::HARD_SETTINGS
        .read()
        .unwrap()
        .get(k)
        .cloned()
        .unwrap_or_default()
}

fn builtin(k: &str) -> String {
    config::BUILTIN_SETTINGS
        .read()
        .unwrap()
        .get(k)
        .cloned()
        .unwrap_or_default()
}

fn apply(variant: &str) {
    reset();
    let json = nta::config_for(variant).expect("known variant");
    assert!(nta::apply_json(json), "{variant}: config parses");
}

fn common_checks(variant: &str, app: &str, display: &str) {
    let name = config::APP_NAME.read().unwrap().clone();
    assert_eq!(name, app, "{variant}: app name");
    // It names the Windows service (unquoted `sc create`), install folder, exe and URI scheme.
    assert!(
        name.chars().all(|c| c.is_ascii_alphanumeric() || c == '-'),
        "{variant}: app name must be letters, digits and hyphens"
    );
    assert_eq!(
        hard(nta::KEY_DISPLAY_NAME),
        display,
        "{variant}: display name"
    );
    assert_eq!(hard(nta::KEY_VARIANT), variant);

    // Servers are locked: overrides win and cannot be saved over.
    assert_eq!(Config::get_option("custom-rendezvous-server"), HOST);
    assert_eq!(Config::get_option("relay-server"), HOST);
    assert_eq!(Config::get_option("api-server"), API);
    assert_eq!(Config::get_option("key"), KEY);
    Config::set_option(
        "custom-rendezvous-server".into(),
        "rs-ny.rustdesk.com".into(),
    );
    Config::set_option("key".into(), "other".into());
    assert_eq!(
        Config::get_option("custom-rendezvous-server"),
        HOST,
        "{variant}: server locked"
    );
    assert_eq!(Config::get_option("key"), KEY, "{variant}: key locked");
    assert_eq!(Config::get_rendezvous_server(), format!("{HOST}:21116"));
    assert_eq!(Config::get_rendezvous_servers(), vec![HOST.to_owned()]);
    assert_eq!(
        builtin("hide-server-settings"),
        "Y",
        "{variant}: server settings hidden"
    );
    assert_eq!(builtin("allow-deep-link-server-settings"), "N");

    // RustDesk update checks off; NTA ships updates.
    assert_eq!(Config::get_option("allow-auto-update"), "N");
    assert_eq!(LocalConfig::get_option("enable-check-update"), "N");
    // Use WebSocket stays off.
    assert!(!config::use_ws(), "{variant}: websocket off");
    // Sign-in / heartbeat must still reach the API server (register-device=N would blank it).
    assert!(
        !Config::no_register_device(),
        "{variant}: API server stays usable"
    );
}

#[test]
fn nta_variants() {
    let home = std::env::temp_dir().join(format!("nta-verify-{}", std::process::id()));
    std::fs::create_dir_all(&home).unwrap();
    std::env::set_var("HOME", &home);
    std::env::set_var("XDG_CONFIG_HOME", home.join(".config"));

    // Host
    apply("host");
    common_checks("host", "NTA-Remote-Host", "NTA Remote Host");
    assert!(config::is_incoming_only() && !config::is_outgoing_only());
    assert!(
        !config::is_disable_installation(),
        "host installs as a service"
    );
    assert!(
        !config::is_disable_settings(),
        "enrolment's --option/--password need settings"
    );
    assert!(config::is_disable_account());
    assert_eq!(
        Config::get_option("verification-method"),
        "use-permanent-password"
    );
    assert_eq!(Config::get_option("approve-mode"), "password");
    assert!(
        !Config::is_disable_change_permanent_password(),
        "enrolment sets --password"
    );
    assert!(Config::is_disable_change_id());
    assert_eq!(builtin("hide-stop-service"), "Y");
    Config::set_option(
        "verification-method".into(),
        "use-temporary-password".into(),
    );
    assert_eq!(
        Config::get_option("verification-method"),
        "use-permanent-password"
    );

    // Quick Support
    apply("quick-support");
    common_checks("quick-support", "NTA-Quick-Support", "NTA Quick Support");
    assert!(config::is_incoming_only() && !config::is_outgoing_only());
    assert!(config::is_disable_installation(), "QS never installs");
    assert!(config::is_disable_settings());
    assert!(config::is_disable_account() && config::is_disable_ab());
    assert_eq!(
        Config::get_option("verification-method"),
        "use-temporary-password"
    );
    assert!(Config::is_disable_change_permanent_password());
    assert_eq!(builtin("hide-network-settings"), "Y");

    assert_eq!(Config::get_option("enable-lan-discovery"), "N", "not discoverable on the LAN");

    // Viewer
    apply("viewer");
    common_checks("viewer", "NTA-Remote-Viewer", "NTA Remote Viewer");
    assert!(config::is_outgoing_only() && !config::is_incoming_only());
    assert!(
        !config::is_disable_account() && !config::is_disable_ab(),
        "sign-in and address books"
    );
    let defaults = UserDefaultConfig::load();
    assert_eq!(
        defaults.get("view_style"),
        "adaptive",
        "fit whole remote desktop"
    );
    assert_eq!(defaults.get("disable_audio"), "Y", "audio muted by default");
    assert_eq!(
        LocalConfig::get_flutter_option("peer-tab-visible"),
        "[true,true,false,false,true]",
        "LAN discovery and address book tabs hidden (fixed): the Viewer lists hosts only"
    );
    // The technician can still change both.
    assert!(!config::OVERWRITE_DISPLAY_SETTINGS
        .read()
        .unwrap()
        .contains_key("view_style"));
    assert!(!config::OVERWRITE_DISPLAY_SETTINGS
        .read()
        .unwrap()
        .contains_key("disable_audio"));

    // Unknown variants are rejected (build.rs refuses them too).
    assert!(nta::config_for("other").is_none());
    let _ = std::fs::remove_dir_all(&home);
}
