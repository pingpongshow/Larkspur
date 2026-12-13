use super::*;

fn terminal(text: &str) -> Terminal {
    let mut t = Terminal::new(20, 4, 100);
    t.feed(text.as_bytes());
    t
}

fn line(t: &Terminal, n: i32) -> (String, Vec<LtCell>) {
    let mut cells = vec![LtCell::default(); 20];
    unsafe { lt_line(t, n, cells.as_mut_ptr(), 20) };
    (cells.iter().map(|c| char::from_u32(c.character).filter(|c| *c != '\0').unwrap_or(' ')).collect::<String>().trim_end().into(), cells)
}

#[test]
fn colours_and_styles() {
    let mut t = terminal("a\x1b[1;31mb\x1b[0;7mc\x1b[0;38;2;1;2;3;4:3md\x1b[0;48;5;21me\x1b[0;2mf");
    t.palette[1] = 0xffcc0000;
    t.palette[TEXT] = 0xff999999;
    t.palette[BACKGROUND] = 0xff101010;
    let (text, cells) = line(&t, 0);
    assert_eq!(text, "abcdef");
    assert_eq!((cells[0].color, cells[0].background, cells[0].flags), (0xff999999, 0, 0));
    assert_eq!((cells[1].color, cells[1].flags), (0xffcc0000, 1));
    assert_eq!((cells[2].color, cells[2].background), (0xff101010, 0xff999999));
    assert_eq!((cells[3].color, cells[3].flags), (0xff010203, 4096));
    assert_eq!(cells[4].background, 0xff0000ff);
    assert_eq!(cells[5].color, 0xff666666);
}

#[test]
fn wide_and_combined_characters() {
    let t = terminal("漢e\u{301}");
    let (_, cells) = line(&t, 0);
    assert_eq!((cells[0].character, cells[0].flags), ('漢' as u32, 16));
    assert_eq!(cells[1].character, 0);
    assert_eq!((cells[2].character, cells[2].flags), ('e' as u32, 32));
    let mut extra = [0; 4];
    assert_eq!(unsafe { lt_combining(&t, 0, 2, extra.as_mut_ptr(), 4) }, 1);
    assert_eq!(extra[0], 0x301);
}

#[test]
fn history_and_what_changed() {
    let mut t = terminal("1\r\n2\r\n3\r\n4\r\n5\r\n6");
    let mut lines = [0u8; 4];
    let mut changes = |t: &mut Terminal| (unsafe { lt_take_changes(t, lines.as_mut_ptr(), 4) }, lines);
    assert_eq!(changes(&mut t), (2, [1; 4]));
    t.feed(b"x");
    assert_eq!(changes(&mut t), (1, [0, 0, 0, 1]));
    assert_eq!((line(&t, -2).0.as_str(), line(&t, 3).0.as_str(), lt_get_state(&t).history), ("1", "6x", 2));
    assert_eq!((line(&t, -3).0.as_str(), line(&t, 4).0.as_str()), ("", ""));
    lt_clear_history(&mut t);
    assert_eq!((lt_get_state(&t).history, lt_get_state(&t).dropped, line(&t, 3).0.as_str()), (0, 2, "6x"));
}

#[test]
fn drops_the_oldest_lines_and_counts_them() {
    let mut t = Terminal::new(20, 4, 100);
    let text: String = (0..30_000).map(|i| format!("{i}\r\n")).collect();
    t.feed(text.as_bytes());
    let state = lt_get_state(&t);
    assert!(state.dropped > 0 && state.history >= 100 && state.history <= 100 + SLACK as i32);
    // The number on each line is how many came before it.
    assert_eq!(line(&t, -state.history).0, state.dropped.to_string());
    lt_set_history(&mut t, 50);
    let state = lt_get_state(&t);
    assert_eq!((state.history, line(&t, -50).0), (50, state.dropped.to_string()));
}

#[test]
fn selecting() {
    let mut t = terminal("one two-three\r\nfour");
    lt_select_begin(&mut t, 1, 0, 5, false);
    assert_eq!(t.term.selection_to_string().as_deref(), Some("two-three"));
    lt_select_begin(&mut t, 0, 0, 8, false);
    lt_select_to(&mut t, 1, 1, true);
    assert_eq!(t.term.selection_to_string().as_deref(), Some("three\nfo"));
    assert_eq!(line(&t, 1).1[1].flags, 128);
    lt_select_all(&mut t);
    assert!(t.term.selection_to_string().unwrap().starts_with("one two-three\nfour"));
    lt_select_none(&mut t);
    assert!(!lt_has_selection(&t));
}

#[test]
fn searching() {
    let mut t = terminal("a.b\r\naxb\r\nA.B\r\nlast\r\nmore\r\nend");
    assert!(t.find("a.b", false));
    assert_eq!(t.search.as_ref().unwrap().current.as_ref().unwrap().start().line, Line(0));
    assert!(t.find_next(true));
    let mut found = [0; 2];
    assert!(unsafe { lt_found(&t, found.as_mut_ptr()) } && found == [-2, -2]);
    t.refresh_matches();
    assert_eq!(t.search.as_ref().unwrap().visible.len(), 1);
    lt_set_view(&mut t, -2, 1);
    t.refresh_matches();
    assert_eq!(t.search.as_ref().unwrap().visible.len(), 2);
    assert_eq!(line(&t, -2).1[2].flags, 256 | 512);
    assert_eq!(line(&t, 0).1[0].flags, 256);
    // And round to the other end.
    assert!(t.find_next(true) && unsafe { lt_found(&t, found.as_mut_ptr()) } && found == [0, 0]);
    assert!(t.find("A.B", true) && !t.find("nothing", false) && !t.find("", false));
}

#[test]
fn links() {
    let mut t = terminal("(https://a.org/b).\r\n\x1b]8;;https://x.org\x1b\\here\x1b]8;;\x1b\\ no");
    let (text, start, end) = t.link(Point::new(Line(0), Column(4))).unwrap();
    assert_eq!((text.as_str(), start.column.0, end.column.0), ("https://a.org/b", 1, 15));
    assert!(t.link(Point::new(Line(0), Column(0))).is_none() && t.link(Point::new(Line(0), Column(17))).is_none());
    let (text, start, end) = t.link(Point::new(Line(1), Column(2))).unwrap();
    assert_eq!((text.as_str(), start.column.0, end.column.0), ("https://x.org", 0, 3));
    assert!(t.link(Point::new(Line(1), Column(6))).is_none());
}

#[test]
fn events() {
    let mut t = terminal("\x1b]0;One\x07\x1b]2;Two\x07\x07\x1b]52;c;aGk=\x07");
    assert_eq!(Vec::from(t.events.clone()), [(1, Some("Two".into())), (2, None), (3, Some("hi".into()))]);
    // Nobody may read the clipboard.
    t.events.clear();
    t.feed(b"\x1b]52;c;?\x07");
    assert!(t.events.is_empty());
}

fn until(t: &mut Terminal, ready: impl Fn(&Terminal) -> bool) -> bool {
    for _ in 0..400 {
        lt_read(t);
        if ready(t) {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    false
}

fn start(t: &mut Terminal, script: &str) -> bool {
    let texts = ["-sh", "-c", script].map(|s| CString::new(s).unwrap());
    let argv = [texts[0].as_ptr(), texts[1].as_ptr(), texts[2].as_ptr(), std::ptr::null()];
    let env = [c"PATH=/usr/bin:/bin".as_ptr(), c"WORD=green".as_ptr(), std::ptr::null()];
    unsafe { lt_start(t, c"/bin/sh".as_ptr(), c"-sh".as_ptr(), argv.as_ptr(), env.as_ptr(), c"/usr".as_ptr()) }
}

#[test]
fn runs_a_program() {
    let mut t = Terminal::new(20, 4, 100);
    assert!(start(&mut t, "echo $0 $WORD $PWD; stty size; read x; echo got $x; exit 3"));
    assert!(until(&mut t, |t| line(t, 1).0 == "4 20"), "{}", t.all_text());
    assert_eq!(line(&t, 0).0, "-sh green /usr");
    assert!(lt_foreground(&t) > 0 && lt_wait(&mut t) == -1);
    t.send("é\r".as_bytes());
    assert!(until(&mut t, |t| t.all_text().contains("got é")), "{}", t.all_text());
    for _ in 0..200 {
        if lt_read(&mut t) == -1 && lt_wait(&mut t) != -1 {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    assert_eq!(libc::WEXITSTATUS(lt_wait(&mut t)), 3);
}

#[test]
fn answers_and_large_input() {
    let mut t = Terminal::new(20, 4, 100);
    assert!(start(&mut t, "stty raw -echo; printf ready; head -c 3000000 | wc -c; sleep 5"));
    assert!(until(&mut t, |t| line(t, 0).0 == "ready"));
    t.send(&vec![b'x'; 3_000_000]);
    for _ in 0..2000 {
        lt_flush(&mut t);
        lt_read(&mut t);
        if t.all_text().contains("3000000") {
            return;
        }
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    panic!("{}", t.all_text());
}

#[test]
fn what_cannot_start() {
    let mut t = Terminal::new(20, 4, 100);
    let argv = [c"x".as_ptr(), std::ptr::null()];
    assert!(!unsafe { lt_start(&mut t, c"/nonexistent".as_ptr(), c"x".as_ptr(), argv.as_ptr(), [std::ptr::null()].as_ptr(), c"/".as_ptr()) });
    assert_eq!(std::io::Error::last_os_error().raw_os_error(), Some(libc::ENOENT));
}
