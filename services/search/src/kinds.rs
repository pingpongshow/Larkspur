//! What files are, as far as searching cares, by the ending of their names.

use std::path::Path;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(i64)]
pub enum Kind {
    Other,
    Folder,
    Image,
    Movie,
    Music,
    Pdf,
    Document,
    Presentation,
    Spreadsheet,
    Text,
    Code,
    Archive,
    /// A folder that is opened as an app.
    App,
}

const ALL: &[(Kind, &str, &[&str])] = &[
    (Kind::Other, "other", &[]),
    (Kind::Folder, "folder", &[]),
    (Kind::Image, "image", &["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tif", "tiff", "heic", "heif", "avif", "ico", "xcf", "psd", "raw", "dng", "cr2", "nef", "arw"]),
    (Kind::Movie, "movie", &["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpg", "mpeg", "wmv", "ogv", "3gp"]),
    (Kind::Music, "music", &["mp3", "flac", "ogg", "oga", "opus", "wav", "m4a", "aac", "aiff", "mid", "midi", "wma"]),
    (Kind::Pdf, "pdf", &["pdf"]),
    (Kind::Document, "document", &["doc", "docx", "odt", "rtf", "pages", "epub", "fodt", "ott", "dotx"]),
    (Kind::Presentation, "presentation", &["ppt", "pptx", "odp", "key"]),
    (Kind::Spreadsheet, "spreadsheet", &["xls", "xlsx", "ods", "numbers", "csv", "tsv"]),
    (Kind::Text, "text", &["txt", "text", "md", "markdown", "rst", "log", "tex", "org", "adoc", "srt", "vtt", "ics", "vcf", "eml", "nfo"]),
    (Kind::Code, "code", &[
        "c", "h", "cc", "cpp", "hpp", "m", "mm", "rs", "swift", "py", "js", "mjs", "ts", "jsx", "tsx", "java", "kt", "go", "rb", "php", "pl", "lua", "sh", "bash",
        "zsh", "fish", "sql", "html", "htm", "css", "scss", "xml", "json", "toml", "yaml", "yml", "ini", "conf", "cfg", "cmake", "r", "jl", "hs", "ml", "cs", "vb",
        "gradle", "patch", "diff", "desktop", "service", "ipynb",
    ]),
    (Kind::App, "app", &[]),
    (Kind::Archive, "archive", &["zip", "tar", "gz", "tgz", "xz", "bz2", "zst", "7z", "rar", "iso", "img", "dmg", "deb", "rpm"]),
];

pub fn is_app(name: &str) -> bool {
    name.len() > 4 && name.ends_with(".app")
}

pub fn ending(name: &str) -> String {
    Path::new(name).extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default()
}

impl Kind {
    pub fn of(name: &str, is_folder: bool) -> Self {
        if is_folder {
            return if is_app(name) { Kind::App } else { Kind::Folder };
        }
        let ending = ending(name);
        ALL.iter().find(|(_, _, endings)| endings.contains(&ending.as_str())).map_or(Kind::Other, |(kind, _, _)| *kind)
    }
    pub fn name(self) -> &'static str {
        ALL.iter().find(|(kind, _, _)| *kind == self).unwrap().1
    }
    pub fn named(name: &str) -> Option<Self> {
        ALL.iter().find(|(_, known, _)| *known == name).map(|(kind, _, _)| *kind)
    }
    pub fn from_number(number: i64) -> Self {
        ALL.iter().find(|(kind, _, _)| *kind as i64 == number).map_or(Kind::Other, |(kind, _, _)| *kind)
    }
}

/// How the text of a file can be had.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Reader {
    Plain,
    Markup,
    Pdf,
    /// A ZIP file with XML in it: the files of office programs and books.
    Office,
}

impl Reader {
    pub fn of(name: &str) -> Option<Self> {
        let ending = ending(name);
        match ending.as_str() {
            "pdf" => Some(Reader::Pdf),
            "docx" | "dotx" | "odt" | "ott" | "pptx" | "odp" | "xlsx" | "ods" | "epub" => Some(Reader::Office),
            "html" | "htm" | "xml" | "fodt" => Some(Reader::Markup),
            "csv" | "tsv" | "rtf" => Some(Reader::Plain),
            _ => match Kind::of(name, false) {
                Kind::Text | Kind::Code => Some(Reader::Plain),
                // Notes without an ending, such as README.
                Kind::Other if ending.is_empty() => Some(Reader::Plain),
                _ => None,
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kinds() {
        assert_eq!(Kind::of("a.PDF", false), Kind::Pdf);
        assert_eq!(Kind::of("a.pdf", true), Kind::Folder);
        assert_eq!(Kind::of("Clock.app", true), Kind::App);
        assert_eq!(Kind::of("Clock.app", false), Kind::Other);
        assert_eq!(Kind::of("README", false), Kind::Other);
        assert_eq!(Kind::from_number(Kind::Music as i64).name(), "music");
        assert_eq!(Kind::named("code"), Some(Kind::Code));
        assert_eq!(Reader::of("README"), Some(Reader::Plain));
        assert_eq!(Reader::of("photo.jpg"), None);
        assert_eq!(Reader::of("letter.odt"), Some(Reader::Office));
    }
}
