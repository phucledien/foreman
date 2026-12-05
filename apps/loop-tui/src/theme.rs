use ratatui::style::Color;

const fn rgb(hex: u32) -> Color {
    Color::Rgb((hex >> 16) as u8, (hex >> 8) as u8, hex as u8)
}

pub const BG: Color = rgb(0x191724);
pub const PANEL: Color = rgb(0x1f1d2e);
pub const BORDER: Color = rgb(0x403d52);
pub const FOCUS: Color = rgb(0xc4a7e7);
pub const TEXT: Color = rgb(0xe0def4);
pub const DIM: Color = rgb(0x6e6a86);
pub const MUTED: Color = rgb(0x524f67);
pub const HEADER: Color = rgb(0x26233a);
pub const SELECTED: Color = rgb(0x332f4a);

pub const LOVE: Color = rgb(0xeb6f92);
pub const GOLD: Color = rgb(0xf6c177);
pub const FOAM: Color = rgb(0x9ccfd8);
pub const IRIS: Color = rgb(0xc4a7e7);
pub const SUBTLE: Color = rgb(0x908caa);
