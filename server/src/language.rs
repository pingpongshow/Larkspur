//! Text that people see, in their language. The catalogs are those of the rest of
//! Larkspur: /usr/share/larkspur/languages/<language>/server.json, which
//! tests/languages_check.py checks against what is marked here with tr.
//! docs/languages.md tells how they work.

use std::collections::HashMap;
use std::sync::OnceLock;

/// The languages there are catalogs for. English is the text itself.
const SUPPORTED: [&str; 4] = ["en", "de", "fr", "es"];

/// The text in the language of the session, or as it is when there is none.
pub fn tr(text: &str) -> String {
    static CATALOG: OnceLock<HashMap<String, String>> = OnceLock::new();
    let catalog = CATALOG.get_or_init(|| load(&folder(), &chosen(|name| std::env::var(name).ok())));
    catalog.get(text).cloned().unwrap_or_else(|| text.to_string())
}

/// From the environment, as gettext does and as LarkspurLanguage does: LANGUAGE first,
/// unless the locale is C, then LC_ALL, LC_MESSAGES and LANG.
fn chosen(get: impl Fn(&str) -> Option<String>) -> String {
    let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].iter().filter_map(|n| get(n)).find(|v| !v.is_empty()).unwrap_or_default();
    let is_plain = locale.is_empty() || locale == "C" || locale == "POSIX" || locale.starts_with("C.");
    let list = if is_plain { String::new() } else { get("LANGUAGE").unwrap_or_default() };
    list.split(':').chain(std::iter::once(locale.as_str())).find_map(code).unwrap_or("en").to_string()
}

/// The supported language that a locale such as "de_AT.UTF-8" asks for.
fn code(locale: &str) -> Option<&'static str> {
    let plain = locale.split(['_', '-', '.', '@']).next().unwrap_or("").to_lowercase();
    if plain == "c" || plain == "posix" { return Some("en") }
    SUPPORTED.iter().find(|s| **s == plain).copied()
}

/// Where the catalogs are: LARKSPUR_LANGUAGES, or the system's.
fn folder() -> String {
    std::env::var("LARKSPUR_LANGUAGES").ok().filter(|f| !f.is_empty()).unwrap_or_else(|| "/usr/share/larkspur/languages".into())
}

fn load(folder: &str, language: &str) -> HashMap<String, String> {
    if language == "en" { return HashMap::new() }
    let path = format!("{folder}/{language}/server.json");
    let Ok(data) = std::fs::read(&path) else { return HashMap::new() };
    match serde_json::from_slice::<HashMap<String, serde_json::Value>>(&data) {
        // Only plain texts: the server counts nothing.
        Ok(all) => all.into_iter().filter_map(|(k, v)| v.as_str().map(|v| (k, v.to_string()))).collect(),
        Err(err) => { tracing::warn!("{path} cannot be read: {err}"); HashMap::new() }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn with(pairs: &[(&str, &str)]) -> String {
        let map: HashMap<String, String> = pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
        chosen(|name| map.get(name).cloned())
    }

    #[test]
    fn languages_come_from_the_environment() {
        assert_eq!(with(&[("LANG", "de_DE.UTF-8")]), "de");
        assert_eq!(with(&[("LANG", "fr_CA.UTF-8"), ("LANGUAGE", "es:fr")]), "es");
        assert_eq!(with(&[("LANG", "C.UTF-8"), ("LANGUAGE", "de")]), "en", "C wins over LANGUAGE");
        assert_eq!(with(&[("LANG", "pt_BR.UTF-8")]), "en", "one without a catalog");
        assert_eq!(with(&[("LC_ALL", "es_MX.UTF-8"), ("LANG", "de_DE.UTF-8")]), "es");
        assert_eq!(with(&[]), "en");
    }

    #[test]
    fn catalogs_are_read() {
        let folder = std::env::temp_dir().join(format!("larkspur-languages-{}", std::process::id()));
        std::fs::create_dir_all(folder.join("de")).unwrap();
        std::fs::write(folder.join("de/server.json"), r#"{"Hello": "Hallo", "{0} files": {"one": "{0} Datei", "other": "{0} Dateien"}}"#).unwrap();
        let catalog = load(folder.to_str().unwrap(), "de");
        assert_eq!(catalog.get("Hello").map(String::as_str), Some("Hallo"));
        assert!(!catalog.contains_key("{0} files"));
        assert!(load(folder.to_str().unwrap(), "en").is_empty());
        assert!(load(folder.to_str().unwrap(), "fr").is_empty(), "a missing catalog");
        std::fs::remove_dir_all(folder).ok();
    }
}
