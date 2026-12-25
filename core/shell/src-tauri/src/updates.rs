//! Update check policy for Findex shell builds.
//! In-app self-updates are disabled by default; users can optionally check `findexmac.com/api/config`
//! to see if a newer release is available.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::cmp::Ordering;
use std::time::Duration;
use tauri::AppHandle;
use tauri_plugin_dialog::{DialogExt, MessageDialogKind};

pub const WEBSITE_ORIGIN: &str = "https://findexmac.com";
pub const WEBSITE_CONFIG_URL: &str = "https://findexmac.com/api/config";
pub const WEBSITE_DOWNLOAD_URL: &str = "https://findexmac.com/download/mac";

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WebsiteUpdateStatus {
    pub current_version: String,
    pub latest_version: Option<String>,
    pub update_available: bool,
    pub download_url: String,
    pub download_filename: Option<String>,
    pub checked: bool,
    pub error: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct WebsiteConfigPayload {
    #[serde(default)]
    version: Option<String>,
    #[serde(default)]
    download_url: Option<String>,
    #[serde(default)]
    download_filename: Option<String>,
}

#[derive(Default)]
pub struct Updates;

impl Updates {
    pub fn snapshot(&self) -> Value {
        Value::Null
    }

    pub fn menu_text(&self) -> Option<(String, bool)> {
        None
    }
}

pub fn installs_itself() -> bool {
    false
}

pub fn start(_app: &AppHandle) {}

pub async fn check(app: &AppHandle, asked: bool) {
    if asked {
        app.dialog()
            .message("Automatic self-updates are disabled in this Findex build. Check the website or GitHub Releases for new versions.")
            .title("Findex Updates")
            .kind(MessageDialogKind::Info)
            .show(|_| {});
    }
}

pub fn offer(_app: &AppHandle) {}

fn split_version(raw: &str) -> (Vec<u64>, Option<Vec<&str>>) {
    let trimmed = raw.trim();
    let no_v = trimmed
        .strip_prefix('v')
        .or_else(|| trimmed.strip_prefix('V'))
        .unwrap_or(trimmed);
    let no_build = no_v.split('+').next().unwrap_or(no_v);
    let (core, pre) = match no_build.split_once('-') {
        Some((c, p)) => (c, (!p.is_empty()).then_some(p)),
        None => (no_build, None),
    };
    let nums = core
        .split('.')
        .map(|part| part.trim().parse::<u64>().unwrap_or(0))
        .collect::<Vec<_>>();
    let pre_parts = pre.map(|p| p.split('.').collect::<Vec<_>>());
    (nums, pre_parts)
}

pub fn compare_versions(current: &str, latest: &str) -> Ordering {
    let (a_nums, a_pre) = split_version(current);
    let (b_nums, b_pre) = split_version(latest);
    let max_len = a_nums.len().max(b_nums.len());
    for i in 0..max_len {
        let a = *a_nums.get(i).unwrap_or(&0);
        let b = *b_nums.get(i).unwrap_or(&0);
        match a.cmp(&b) {
            Ordering::Equal => continue,
            ord => return ord,
        }
    }
    match (a_pre, b_pre) {
        (None, None) => Ordering::Equal,
        (None, Some(_)) => Ordering::Greater,
        (Some(_), None) => Ordering::Less,
        (Some(ap), Some(bp)) => {
            let max_pre = ap.len().max(bp.len());
            for i in 0..max_pre {
                match (ap.get(i), bp.get(i)) {
                    (None, Some(_)) => return Ordering::Less,
                    (Some(_), None) => return Ordering::Greater,
                    (Some(x), Some(y)) => {
                        let ord = match (x.parse::<u64>(), y.parse::<u64>()) {
                            (Ok(xn), Ok(yn)) => xn.cmp(&yn),
                            (Ok(_), Err(_)) => Ordering::Less,
                            (Err(_), Ok(_)) => Ordering::Greater,
                            (Err(_), Err(_)) => x.cmp(y),
                        };
                        if ord != Ordering::Equal {
                            return ord;
                        }
                    }
                    (None, None) => break,
                }
            }
            Ordering::Equal
        }
    }
}

pub fn resolve_download_url(raw: Option<&str>) -> String {
    let Some(trimmed) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return WEBSITE_DOWNLOAD_URL.to_string();
    };
    if trimmed.starts_with('/') && !trimmed.starts_with("//") {
        return format!("{WEBSITE_ORIGIN}{trimmed}");
    }
    if trimmed.starts_with(&format!("{WEBSITE_ORIGIN}/")) {
        return trimmed.to_string();
    }
    WEBSITE_DOWNLOAD_URL.to_string()
}

pub async fn check_website_update(current_version: &str) -> WebsiteUpdateStatus {
    let config_url = std::env::var("FINDEX_UPDATE_CONFIG_URL")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| WEBSITE_CONFIG_URL.to_string());

    let client = match reqwest::Client::builder()
        .timeout(Duration::from_secs(8))
        .build()
    {
        Ok(c) => c,
        Err(err) => {
            return WebsiteUpdateStatus {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                download_url: WEBSITE_DOWNLOAD_URL.to_string(),
                download_filename: None,
                checked: true,
                error: Some(err.to_string()),
            };
        }
    };

    let response = match client.get(&config_url).send().await {
        Ok(r) => r,
        Err(err) => {
            return WebsiteUpdateStatus {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                download_url: WEBSITE_DOWNLOAD_URL.to_string(),
                download_filename: None,
                checked: true,
                error: Some(err.to_string()),
            };
        }
    };

    let response = match response.error_for_status() {
        Ok(r) => r,
        Err(err) => {
            return WebsiteUpdateStatus {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                download_url: WEBSITE_DOWNLOAD_URL.to_string(),
                download_filename: None,
                checked: true,
                error: Some(err.to_string()),
            };
        }
    };

    let payload: WebsiteConfigPayload = match response.json().await {
        Ok(p) => p,
        Err(err) => {
            return WebsiteUpdateStatus {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                download_url: WEBSITE_DOWNLOAD_URL.to_string(),
                download_filename: None,
                checked: true,
                error: Some(err.to_string()),
            };
        }
    };

    let latest_version = payload
        .version
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let update_available = latest_version
        .as_deref()
        .is_some_and(|latest| compare_versions(current_version, latest) == Ordering::Less);
    let download_url = resolve_download_url(payload.download_url.as_deref());
    let download_filename = payload
        .download_filename
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

    WebsiteUpdateStatus {
        current_version: current_version.to_string(),
        latest_version,
        update_available,
        download_url,
        download_filename,
        checked: true,
        error: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn self_updates_are_disabled_by_default() {
        let updates = Updates::default();
        assert_eq!(updates.snapshot(), Value::Null);
        assert_eq!(updates.menu_text(), None);
        assert!(!installs_itself());
    }

    #[test]
    fn compare_versions_handles_semver_and_prerelease() {
        assert_eq!(compare_versions("0.7.0", "0.7.1"), Ordering::Less);
        assert_eq!(compare_versions("0.9.9", "0.10.0"), Ordering::Less);
        assert_eq!(compare_versions("0.7.0-beta.3", "0.7.0"), Ordering::Less);
        assert_eq!(compare_versions("0.7.0", "v0.7.0"), Ordering::Equal);
        assert_eq!(compare_versions("0.7.1", "0.7.0"), Ordering::Greater);
        assert_eq!(compare_versions("0.7.0-beta.2", "0.7.0-beta.10"), Ordering::Less);
    }

    #[test]
    fn resolve_download_url_restricts_to_findex_origin() {
        assert_eq!(
            resolve_download_url(Some("/download/mac")),
            "https://findexmac.com/download/mac"
        );
        assert_eq!(
            resolve_download_url(Some("https://findexmac.com/downloads/Findex-0.8.0-arm64.dmg")),
            "https://findexmac.com/downloads/Findex-0.8.0-arm64.dmg"
        );
        assert_eq!(
            resolve_download_url(Some("https://evil.example/Findex.dmg")),
            WEBSITE_DOWNLOAD_URL
        );
        assert_eq!(
            resolve_download_url(Some("//evil.example/Findex.dmg")),
            WEBSITE_DOWNLOAD_URL
        );
        assert_eq!(
            resolve_download_url(Some("https://findexmac.com/download")),
            "https://findexmac.com/download"
        );
        assert_eq!(resolve_download_url(None), WEBSITE_DOWNLOAD_URL);
    }
}
