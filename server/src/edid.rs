//! Reads which monitor is connected from its EDID, the small data sheet that
//! every monitor sends along.

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Monitor {
    /// The three letters registered for the maker, such as "DEL".
    pub make: String,
    pub model: String,
    pub serial: String,
}

impl Monitor {
    pub fn read(edid: &[u8]) -> Option<Self> {
        let block = edid.get(..128)?;
        let sum = block.iter().fold(0u8, |sum, byte| sum.wrapping_add(*byte));
        if block[..8] != [0, 255, 255, 255, 255, 255, 255, 0] || sum != 0 {
            return None;
        }
        let maker = u16::from_be_bytes([block[8], block[9]]);
        let letter = |shift: u16| (b'A' - 1 + (maker >> shift & 31) as u8) as char;
        let make = [10, 5, 0].map(letter).iter().filter(|c| c.is_ascii_uppercase()).collect();

        // Four descriptions follow, some of them text.
        let text = |kind: u8| {
            let part = (54..126).step_by(18).map(|at| &block[at..at + 18]);
            part.into_iter().find(|d| d[..3] == [0, 0, 0] && d[3] == kind).map(|d| {
                let line = d[5..].iter().take_while(|b| **b != b'\n');
                line.map(|b| if (b' '..=b'~').contains(b) { *b as char } else { '?' }).collect::<String>().trim().to_string()
            })
        };
        let number = u32::from_le_bytes(block[12..16].try_into().unwrap());
        let product = u16::from_le_bytes([block[10], block[11]]);
        Some(Self {
            make,
            model: text(0xfc).filter(|t| !t.is_empty()).unwrap_or_else(|| format!("{product:04X}")),
            serial: text(0xff).filter(|t| !t.is_empty()).unwrap_or_else(|| number.to_string()),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> Vec<u8> {
        let mut edid = vec![0; 128];
        edid[..8].copy_from_slice(&[0, 255, 255, 255, 255, 255, 255, 0]);
        // D = 4, E = 5, L = 12.
        edid[8..10].copy_from_slice(&(4u16 << 10 | 5 << 5 | 12).to_be_bytes());
        edid[10..12].copy_from_slice(&0xa0c4u16.to_le_bytes());
        edid[12..16].copy_from_slice(&77u32.to_le_bytes());
        edid[72..90].copy_from_slice(b"\0\0\0\xfc\0DELL U2723QE\n");
        seal(&mut edid);
        edid
    }

    fn seal(edid: &mut [u8]) {
        edid[127] = 0;
        edid[127] = edid.iter().fold(0u8, |sum, byte| sum.wrapping_sub(*byte));
    }

    #[test]
    fn reads_names() {
        let monitor = Monitor::read(&sample()).unwrap();
        assert_eq!((&*monitor.make, &*monitor.model, &*monitor.serial), ("DEL", "DELL U2723QE", "77"));
    }

    #[test]
    fn falls_back_to_numbers() {
        let mut edid = sample();
        edid[72..90].fill(0);
        seal(&mut edid);
        assert_eq!(Monitor::read(&edid).unwrap().model, "A0C4");
    }

    #[test]
    fn rejects_damaged_data() {
        let mut edid = sample();
        edid[80] ^= 1;
        assert_eq!(Monitor::read(&edid), None);
        assert_eq!(Monitor::read(&edid[..100]), None);
        assert_eq!(Monitor::read(&[]), None);
    }
}
