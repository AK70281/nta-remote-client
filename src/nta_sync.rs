//! NTA Remote Host: heartbeat handling (NTA modification, see NTA-MODIFICATIONS.md).
//! The NTA Remote manager tells the host its name in NTA Remote and asks for an unattended
//! password when it has none; see `handle_heartbeat`.

use crate::nta::{host_password_signed_msg, KEY_NTA_NAME, VARIANT};
use hbb_common::{config, log};
use serde_json::Value;
use std::collections::HashMap;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
static PASSWORD_REPORT_RUNNING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// NTA Remote Host only: act on the manager's heartbeat reply.
/// - `nta_name`: the name this computer has in NTA Remote, shown in the host app.
/// - `nta_need_password`: NTA Remote has no unattended password for this computer. The host sets
///   a new random one and sends it to the manager signed with its device key (the key the ID
///   server holds for this ID), so only this computer can set its own stored password. The host
///   is the only place unattended passwords come from, so the two can never disagree.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn handle_heartbeat(rsp: &mut HashMap<&str, Value>) {
    let name = rsp.remove("nta_name");
    let need_password = rsp.remove("nta_need_password").and_then(|v| v.as_bool()) == Some(true);
    let update = rsp.remove("nta_update");
    if VARIANT != Some("host") {
        return;
    }
    #[cfg(target_os = "windows")]
    {
        static CURSOR_FIX: std::sync::Once = std::sync::Once::new();
        CURSOR_FIX.call_once(crate::platform::windows::nta_disable_cursor_suppression);
    }
    if let Some(name) = name {
        let name: String = name.as_str().unwrap_or_default().trim().chars().take(80).collect();
        if config::Config::get_option(KEY_NTA_NAME) != name {
            config::Config::set_option(KEY_NTA_NAME.to_owned(), name);
        }
    }
    #[cfg(target_os = "windows")]
    if let Some(u) = update.as_ref().and_then(Value::as_object) {
        let text = |k: &str| u.get(k).and_then(Value::as_str).unwrap_or_default().to_owned();
        let size = u.get("size").and_then(Value::as_u64).unwrap_or_default();
        let build = match u.get("build") {
            Some(Value::Number(n)) => n.to_string(),
            Some(Value::String(b)) => b.clone(),
            _ => String::new(),
        };
        if size > 0 && !text("url").is_empty() && text("sha256").len() == 64
            && build != crate::nta::build_number()
        {
            crate::updater::nta_update(text("url"), size, text("sha256"), build);
        }
    }
    #[cfg(not(target_os = "windows"))]
    let _ = update;
    if need_password
        && !PASSWORD_REPORT_RUNNING.swap(true, std::sync::atomic::Ordering::SeqCst)
    {
        hbb_common::tokio::spawn(async {
            if let Err(err) = report_new_password().await {
                log::warn!("Unattended password not stored in NTA Remote yet: {err}");
            }
            PASSWORD_REPORT_RUNNING.store(false, std::sync::atomic::Ordering::SeqCst);
        });
    }
}


#[cfg(not(any(target_os = "android", target_os = "ios")))]
async fn report_new_password() -> Result<(), String> {
    use hbb_common::rand::{distributions::Alphanumeric, rngs::OsRng, Rng};
    use hbb_common::sodiumoxide::crypto::sign;

    let api_server = crate::ui_interface::get_api_server();
    if api_server.is_empty() || crate::is_public(&api_server) {
        return Err("no NTA Remote server".to_owned());
    }
    let id = config::Config::get_id();
    let kp = config::Config::get_key_pair();
    let sk = sign::SecretKey::from_slice(&kp.0).ok_or("no device key")?;
    let password: String = OsRng.sample_iter(&Alphanumeric).take(20).map(char::from).collect();
    if !config::Config::set_permanent_password(&password) {
        return Err("this computer refused the new password".to_owned());
    }
    let mut timestamp = (hbb_common::get_time() / 1000).to_string();
    let url = format!("{api_server}/api/nta/host-password");
    for attempt in 0..2 {
        let signature = sign::sign_detached(&host_password_signed_msg(&id, &password, &timestamp), &sk);
        let body = serde_json::json!({
            "id": &id,
            "uuid": crate::encode64(hbb_common::get_uuid()),
            "password": &password,
            "timestamp": &timestamp,
            "signature": crate::encode64(signature.to_bytes()),
        })
        .to_string();
        let response = crate::post_request(url.clone(), body, "")
            .await
            .map_err(|e| e.to_string())?;
        let response: Value = serde_json::from_str(&response).map_err(|_| "invalid reply".to_owned())?;
        if response.get("accepted").and_then(Value::as_bool) == Some(true) {
            log::info!("Unattended password set and stored in NTA Remote");
            return Ok(());
        }
        match response.get("server_time").and_then(Value::as_i64) {
            Some(t) if attempt == 0 => timestamp = t.to_string(),
            _ => {
                return Err(response
                    .get("error")
                    .and_then(Value::as_str)
                    .unwrap_or("refused")
                    .to_owned())
            }
        }
    }
    Err("refused".to_owned())
}
