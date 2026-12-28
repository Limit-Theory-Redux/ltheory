//! What the drums play in a bar.

use super::Family;

/// Strokes of a bar, one character for each step: how hard from 1 to 9, or `-` for none.
pub(crate) type Row = &'static str;

/// One bar of every row of drums. Where there are two, the second ends a phrase of four bars.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Groove {
    pub great: [Row; 2],
    pub middle: [Row; 2],
    pub small: Row,
}

const fn groove(great: [Row; 2], middle: [Row; 2], small: Row) -> Groove {
    Groove {
        great,
        middle,
        small,
    }
}

/// The strokes of a row: the step, and how hard from 0 to 1.
pub(crate) fn strokes(row: Row) -> impl Iterator<Item = (usize, f64)> {
    row.bytes()
        .enumerate()
        .filter(|(_, c)| c.is_ascii_digit())
        .map(|(i, c)| (i, (c - b'0') as f64 / 9.0))
}

impl Family {
    pub(crate) fn grooves(self) -> &'static [Groove] {
        match self {
            Family::Siege => {
                const {
                    &[
                        groove(
                            ["9-------8--7----", "9-------8--7--8-"],
                            ["----6-55----6-55", "----6-55----6677"],
                            "5-335-335-335-33",
                        ),
                        groove(
                            ["9--8----8-------", "9--8----8---8-7-"],
                            ["------6-----6-66", "------6--66-6666"],
                            "4-3-5-3-4-3-5-34",
                        ),
                        groove(
                            ["9-----7-8-----7-", "9-----7-8---7-7-"],
                            ["---5----66-5----", "---5----66-56667"],
                            "5353535353535354",
                        ),
                    ]
                }
            }
            Family::Hunt => {
                const {
                    &[
                        groove(
                            ["9-----8-----", "9-----8--8-7"],
                            ["---6-6---6-6", "---6-6---678"],
                            "533533533533",
                        ),
                        groove(
                            ["9--7--8-----", "9--7--8--7--"],
                            ["-----6---656", "-----6-66666"],
                            "5-3533-35335",
                        ),
                        groove(
                            ["9----88-----", "9----88---8-"],
                            ["--6------6-6", "--6-6----667"],
                            "533533533555",
                        ),
                    ]
                }
            }
            Family::Machine => {
                const {
                    &[
                        groove(
                            ["9-----8---7-----", "9-----8---7---8-"],
                            ["----7-------7---", "----7---6---7-77"],
                            "5353535353535353",
                        ),
                        groove(
                            ["9--8--8---------", "9--8--8-----8-8-"],
                            ["--------7--5----", "--------7--57-77"],
                            "3-533-533-533-53",
                        ),
                        groove(
                            ["9---------8-----", "9-8-------8--8--"],
                            ["----7-7-----7---", "----7-7-----7-67"],
                            "5335533553355335",
                        ),
                    ]
                }
            }
            Family::March => {
                const {
                    &[
                        groove(
                            ["9-----8-9-------", "9-----8-9---8---"],
                            ["----6-----6-6-66", "----6-----6-6677"],
                            "5-355-355-355535",
                        ),
                        groove(
                            ["9--9--9---------", "9--9--9---8-8-8-"],
                            ["--------7-6-7---", "--------7-6-7-77"],
                            "5-335-335-335-33",
                        ),
                        groove(
                            ["9---8---9-9-----", "9---8---9-9-9-8-"],
                            ["------6-----6-66", "------6-----6677"],
                            "5353535353535555",
                        ),
                    ]
                }
            }
            Family::Seven => {
                const {
                    &[
                        groove(
                            ["9---8---8-----", "9---8---8---8-"],
                            ["----------6-66", "------6---6-67"],
                            "53535353535353",
                        ),
                        groove(
                            ["9-----8---8---", "9-----8---8-8-"],
                            ["----6-------66", "----6---6---67"],
                            "53353353353553",
                        ),
                    ]
                }
            }
        }
    }
}
