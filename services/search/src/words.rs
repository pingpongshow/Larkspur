//! How names and texts are cut into words, so that people find them the way
//! they think of them.

/// Writing without spaces between words. Each character counts as one.
fn stands_alone(c: char) -> bool {
    matches!(c as u32, 0x3040..=0x30FF | 0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xAC00..=0xD7AF | 0xF900..=0xFAFF | 0x20000..=0x2FFFF | 0x0E00..=0x0EFF)
}

/// Puts spaces where the index would not see a border.
pub fn spaced(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 16);
    for c in text.chars() {
        if stands_alone(c) {
            out.push(' ');
            out.push(c);
            out.push(' ');
        } else {
            out.push(if c == '\0' { ' ' } else { c });
        }
    }
    out
}

/// A name as it is, and cut where it changes from small to capital letters or
/// between letters and digits: `taxReport2026` is found by `report` too.
pub fn of_name(name: &str) -> String {
    let mut cut = String::with_capacity(name.len() + 8);
    let letters: Vec<char> = name.chars().collect();
    for (i, &c) in letters.iter().enumerate() {
        if i > 0 {
            let last = letters[i - 1];
            let next_is_small = letters.get(i + 1).is_some_and(|n| n.is_lowercase());
            let border = last.is_lowercase() && c.is_uppercase()
                || last.is_uppercase() && c.is_uppercase() && next_is_small
                || last.is_alphabetic() && c.is_ascii_digit()
                || last.is_ascii_digit() && c.is_alphabetic();
            if border {
                cut.push(' ');
            }
        }
        cut.push(c);
    }
    let name = spaced(name);
    let cut = spaced(&cut);
    if cut == name { name } else { format!("{name} {cut}") }
}

/// What someone typed, for the index: all words must be there, and the ones
/// that may not be finished yet can go on. Nothing if there is no word in it.
pub fn query(text: &str, all_may_go_on: bool) -> Option<String> {
    let mut parts: Vec<(String, bool)> = Vec::new();
    for (i, piece) in text.split('"').enumerate() {
        // Between quotes, words must follow each other.
        if i % 2 == 1 {
            parts.push((piece.to_string(), false));
        } else {
            parts.extend(piece.split_whitespace().map(|word| (word.to_string(), true)));
        }
    }
    let ends_open = !text.ends_with(char::is_whitespace);
    let parts: Vec<_> = parts
        .into_iter()
        .filter_map(|(part, is_word)| {
            let words: Vec<String> = spaced(&part).split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).map(String::from).collect();
            (!words.is_empty()).then(|| (words.join(" "), is_word))
        })
        .collect();
    if parts.is_empty() {
        return None;
    }
    let last = parts.len() - 1;
    let all: Vec<String> = parts
        .iter()
        .enumerate()
        .map(|(i, (words, is_word))| {
            let goes_on = *is_word && (all_may_go_on || i == last && ends_open);
            format!("\"{words}\"{}", if goes_on { " *" } else { "" })
        })
        .collect();
    Some(all.join(" AND "))
}

/// For comparing names with what was typed: small letters without accents.
pub fn plain(text: &str) -> String {
    text.chars().flat_map(char::to_lowercase).map(|c| match c {
        'à'..='å' | 'ā' | 'ă' | 'ą' => 'a',
        'ç' | 'ć' | 'č' => 'c',
        'è'..='ë' | 'ē' | 'ę' | 'ě' => 'e',
        'ì'..='ï' | 'ī' => 'i',
        'ñ' | 'ń' | 'ň' => 'n',
        'ò'..='ö' | 'ō' | 'ő' => 'o',
        'ù'..='ü' | 'ū' | 'ů' | 'ű' => 'u',
        'ý' | 'ÿ' => 'y',
        'ś' | 'š' => 's',
        'ź' | 'ż' | 'ž' => 'z',
        _ => c,
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        assert_eq!(of_name("notes.txt"), "notes.txt");
        assert_eq!(of_name("taxReport2026.pdf"), "taxReport2026.pdf tax Report 2026.pdf");
        assert_eq!(of_name("HTMLPage"), "HTMLPage HTML Page");
        assert_eq!(spaced("東京a"), " 東  京 a");
    }

    #[test]
    fn queries() {
        assert_eq!(query("tax rep", false).unwrap(), "\"tax\" AND \"rep\" *");
        assert_eq!(query("tax rep", true).unwrap(), "\"tax\" * AND \"rep\" *");
        assert_eq!(query("tax ", false).unwrap(), "\"tax\"");
        assert_eq!(query("\"dear anna\" let", false).unwrap(), "\"dear anna\" AND \"let\" *");
        assert_eq!(query("budget-2026.csv", false).unwrap(), "\"budget 2026 csv\" *");
        assert_eq!(query(" - ", false), None);
        assert_eq!(query("a\" OR b", false).unwrap(), "\"a\" AND \"OR b\"");
    }

    #[test]
    fn comparing() {
        assert_eq!(plain("Müller ÉTÉ"), "muller ete");
    }
}
