//! Gets the words out of documents. Anyone can send a document that is broken
//! on purpose, so all but plain text is read by a process of its own, which
//! may use little memory and time, change nothing, and reach no other computer.

use std::{
    fs::File,
    io::{Read, Write},
    os::unix::process::CommandExt,
    path::Path,
    process::{Command, Stdio},
    time::{Duration, Instant},
};

use crate::kinds::{ending, Reader};

/// More words than these do not help to find a document.
const LONGEST: usize = 1 << 20;
const LARGEST_TEXT: u64 = 16 << 20;
const LARGEST_DOCUMENT: u64 = 200 << 20;
const FLAG: &str = "--read";
const PATIENCE: Duration = Duration::from_secs(20);

/// The text of a file, or none if it has none that can be read.
pub fn read(path: &Path) -> Option<String> {
    let name = path.file_name()?.to_string_lossy().into_owned();
    let reader = Reader::of(&name)?;
    let size = std::fs::symlink_metadata(path).ok().filter(|m| m.is_file())?.len();
    let text = match reader {
        Reader::Plain | Reader::Markup if size <= LARGEST_TEXT => {
            let text = plain(path)?;
            match ending(&name).as_str() {
                "rtf" => without_rtf(&text),
                _ if reader == Reader::Markup => without_tags(&text),
                _ => text,
            }
        }
        Reader::Pdf | Reader::Office if size <= LARGEST_DOCUMENT => apart(reader, path)?,
        _ => return None,
    };
    (!text.trim().is_empty()).then_some(text)
}

fn plain(path: &Path) -> Option<String> {
    let mut bytes = Vec::new();
    File::open(path).ok()?.take(LONGEST as u64).read_to_end(&mut bytes).ok()?;
    if bytes.starts_with(&[0xFF, 0xFE]) || bytes.starts_with(&[0xFE, 0xFF]) {
        let is_big = bytes[0] == 0xFE;
        let units = bytes[2..].chunks_exact(2).map(|b| if is_big { u16::from_be_bytes([b[0], b[1]]) } else { u16::from_le_bytes([b[0], b[1]]) });
        return Some(char::decode_utf16(units).map(|c| c.unwrap_or(' ')).collect());
    }
    if bytes.iter().take(8192).any(|b| *b == 0) {
        return None;
    }
    Some(match String::from_utf8(bytes) {
        Ok(text) => text,
        // Old files of Western languages. A character cut off at the end is no reason.
        Err(error) if error.utf8_error().error_len().is_none() => String::from_utf8_lossy(error.as_bytes()).into_owned(),
        Err(error) => error.as_bytes().iter().map(|b| *b as char).collect(),
    })
}

/// Only what is between the tags. Words do not run together across them.
pub fn without_tags(text: &str) -> String {
    let (mut out, mut rest) = (String::with_capacity(text.len() / 2), text);
    while let Some(start) = rest.find('<') {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        // A word may be bold in part.
        let tag = rest[1..].trim_start_matches('/').split(|c: char| !c.is_ascii_alphanumeric()).next().unwrap_or_default();
        if !INLINE.iter().any(|known| known.eq_ignore_ascii_case(tag)) {
            out.push(' ');
        }
        let lower = rest.get(..8).map(str::to_ascii_lowercase).unwrap_or_default();
        let skipped = ["script", "style"].iter().find(|tag| lower[1.min(lower.len())..].starts_with(**tag));
        let end = match skipped {
            _ if rest.starts_with("<!--") => rest.find("-->").map(|i| i + 3),
            Some(tag) => {
                let close = format!("</{tag}");
                let at = rest.find(&close).or_else(|| rest.find(&close.to_uppercase()));
                at.and_then(|at| rest[at..].find('>').map(|i| at + i + 1))
            }
            None => rest.find('>').map(|i| i + 1),
        };
        match end {
            Some(end) => rest = &rest[end..],
            None => rest = "",
        }
    }
    out.push_str(rest);
    with_letters(&out)
}

const INLINE: &[&str] = &["a", "abbr", "b", "big", "cite", "code", "del", "em", "font", "i", "ins", "kbd", "mark", "q", "s", "small", "span", "strong", "sub", "sup", "tt", "u", "wbr"];

/// Puts in the letters that are written as names, such as `&eacute;`.
fn with_letters(text: &str) -> String {
    use quick_xml::escape::resolve_html5_entity;
    let (mut out, mut rest) = (String::with_capacity(text.len()), text);
    while let Some(start) = rest.find('&') {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        let end = rest.bytes().take(40).position(|b| b == b';');
        let letter = end.and_then(|end| {
            let name = &rest[1..end];
            match name.strip_prefix('#') {
                Some(number) => number.strip_prefix(['x', 'X']).map_or_else(|| number.parse().ok(), |hex| u32::from_str_radix(hex, 16).ok())
                    .and_then(char::from_u32).map(String::from),
                None => resolve_html5_entity(name).map(String::from),
            }
        });
        match (letter, end) {
            (Some(letter), Some(end)) => {
                out.push_str(&letter);
                rest = &rest[end + 1..];
            }
            _ => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out + rest
}

fn without_rtf(text: &str) -> String {
    let (mut out, mut letters) = (String::new(), text.chars().peekable());
    while let Some(c) = letters.next() {
        match c {
            '{' | '}' => out.push(' '),
            '\\' => {
                let mut word = String::new();
                while let Some(c) = letters.peek().copied().filter(|c| c.is_ascii_alphanumeric() || *c == '-') {
                    word.push(c);
                    letters.next();
                }
                if word.is_empty() {
                    // Two digits for a letter of the old kind.
                    if letters.next() == Some('\'') {
                        let code: String = letters.by_ref().take(2).collect();
                        out.extend(u8::from_str_radix(&code, 16).ok().map(char::from));
                    }
                } else if letters.peek() == Some(&' ') {
                    letters.next();
                }
                if matches!(word.as_str(), "par" | "line" | "tab" | "cell" | "row") {
                    out.push(' ');
                }
            }
            c => out.push(c),
        }
    }
    out
}

// MARK: The other process

fn apart(reader: Reader, path: &Path) -> Option<String> {
    let kind = if reader == Reader::Pdf { "pdf" } else { "office" };
    let mut child = Command::new("/proc/self/exe")
        .args([FLAG, kind])
        .arg(path)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        // It and what it starts can be ended together.
        .process_group(0)
        .spawn()
        .ok()?;
    let group = child.id() as i32;
    let mut output = child.stdout.take()?;
    let reading = std::thread::spawn(move || {
        let mut bytes = Vec::new();
        let _ = output.by_ref().take(LONGEST as u64).read_to_end(&mut bytes);
        bytes
    });
    let start = Instant::now();
    let is_fine = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status.success(),
            // It may go on writing more than is wanted.
            Ok(None) if start.elapsed() < PATIENCE && !reading.is_finished() => std::thread::sleep(Duration::from_millis(10)),
            Ok(None) if reading.is_finished() && start.elapsed() < PATIENCE => {
                std::thread::sleep(Duration::from_millis(20));
                if !matches!(child.try_wait(), Ok(Some(_))) {
                    unsafe { libc::kill(-group, libc::SIGKILL) };
                    let _ = child.wait();
                }
                break true;
            }
            _ => {
                unsafe { libc::kill(-group, libc::SIGKILL) };
                let _ = child.wait();
                break false;
            }
        }
    };
    let bytes = reading.join().ok()?;
    is_fine.then(|| String::from_utf8_lossy(&bytes).into_owned())
}

/// The other side. Returns false if this process was not started for it.
pub fn run_if_asked() -> bool {
    let words: Vec<_> = std::env::args_os().collect();
    if words.len() != 4 || words[1] != FLAG {
        return false;
    }
    let path = Path::new(&words[3]);
    let limit = |what, amount: u64| unsafe {
        libc::setrlimit(what, &libc::rlimit { rlim_cur: amount, rlim_max: amount });
    };
    limit(libc::RLIMIT_AS, 1 << 30);
    limit(libc::RLIMIT_CPU, 10);
    limit(libc::RLIMIT_CORE, 0);
    if let Err(error) = only_read() {
        eprintln!("cannot be kept apart: {error}");
        std::process::exit(1);
    }
    if words[2] == "pdf" {
        let error = Command::new("pdftotext").args(["-q", "-l", "300", "-enc", "UTF-8", "-nopgbrk"]).arg(path).arg("-").exec();
        eprintln!("pdftotext: {error}");
        std::process::exit(1);
    }
    match office(path) {
        Some(text) => drop(std::io::stdout().write_all(text.as_bytes())),
        None => std::process::exit(1),
    }
    true
}

/// From here on this process can write no file and open no connection.
fn only_read() -> Result<(), landlock::RulesetError> {
    use landlock::*;
    let abi = ABI::V5;
    Ruleset::default()
        .set_compatibility(CompatLevel::BestEffort)
        .handle_access(AccessFs::from_all(abi))?
        .handle_access(AccessNet::from_all(abi))?
        .create()?
        .add_rules(path_beneath_rules(["/"], AccessFs::from_read(abi)))?
        .restrict_self()?;
    Ok(())
}

fn office(path: &Path) -> Option<String> {
    let mut archive = zip::ZipArchive::new(File::open(path).ok()?).ok()?;
    let mut parts: Vec<String> = archive.file_names().flatten().filter(|name| has_text(name)).map(String::from).collect();
    parts.sort_by_key(|name| (name.len(), name.clone()));
    let mut out = String::new();
    for name in parts {
        let Ok(part) = archive.by_name(&name) else { continue };
        let mut bytes = Vec::new();
        // It may claim to be small and grow without end.
        if part.take(32 << 20).read_to_end(&mut bytes).is_err() {
            continue;
        }
        from_xml(&bytes, &mut out);
        if out.len() >= LONGEST {
            break;
        }
    }
    Some(out)
}

fn has_text(name: &str) -> bool {
    matches!(name, "content.xml" | "word/document.xml" | "word/footnotes.xml" | "xl/sharedStrings.xml")
        || name.starts_with("ppt/slides/slide") && name.ends_with(".xml")
        || name.starts_with("ppt/notesSlides/") && name.ends_with(".xml")
        || name.ends_with(".xhtml")
        || name.ends_with(".html")
        || name.ends_with(".htm")
}

/// Pieces of a word may be in tags of their own, so only the ends of
/// paragraphs, cells and the like part words.
fn from_xml(bytes: &[u8], out: &mut String) {
    use quick_xml::{events::Event, Reader};
    let text = String::from_utf8_lossy(bytes);
    let mut reader = Reader::from_str(&text);
    reader.config_mut().check_end_names = false;
    let mut skips = 0;
    while out.len() < LONGEST {
        match reader.read_event() {
            Ok(Event::Text(text)) if skips == 0 => out.push_str(&text),
            Ok(Event::GeneralRef(name)) if skips == 0 => out.push(match &*name {
                "amp" => '&',
                "lt" => '<',
                "gt" => '>',
                "quot" => '"',
                "apos" => '\'',
                _ => ' ',
            }),
            Ok(Event::Start(tag)) if matches!(tag.local_name().as_ref(), "script" | "style") => skips += 1,
            Ok(Event::End(tag)) => match tag.local_name().as_ref() {
                "script" | "style" => skips -= 1,
                "r" | "t" | "span" | "a" | "" | "i" | "em" | "strong" | "rPr" => {}
                _ => out.push(' '),
            },
            Ok(Event::Empty(tag)) if matches!(tag.local_name().as_ref(), "tab" | "br" | "s" | "line-break" | "cr") => out.push(' '),
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    out.push('\n');
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tags() {
        assert_eq!(without_tags("<p>Dear <b>Anna</b>&amp;Ben<style>x{}</style><!-- <no> -->!").split_whitespace().collect::<Vec<_>>(), ["Dear", "Anna&Ben", "!"]);
        assert_eq!(without_tags("<p>L<b>is</b>bon, caf&eacute; &#8364;&#x41;&nope;&").trim(), "Lisbon, café €A&nope;&");
        assert_eq!(without_tags("a < b").trim(), "a");
        assert_eq!(without_tags("<ü").trim(), "");
        assert_eq!(without_tags("<SCRIPTé").trim(), "");
    }

    #[test]
    fn rtf() {
        assert_eq!(without_rtf(r"{\rtf1\ansi Dear \b Anna\b0 , caf\'e9\par Bye}").split_whitespace().collect::<Vec<_>>(), ["Dear", "Anna,", "café", "Bye"]);
    }

    #[test]
    fn xml() {
        let mut out = String::new();
        from_xml(b"<w:p><w:r><w:t>Invo</w:t></w:r><w:r><w:t>ice &amp; more</w:t></w:r></w:p><w:p><w:t>Next</w:t></w:p>", &mut out);
        assert_eq!(out.split_whitespace().collect::<Vec<_>>(), ["Invoice", "&", "more", "Next"]);
    }
}
