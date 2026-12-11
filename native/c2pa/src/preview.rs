//! Bounded preview decoding for formats that some platforms cannot decode:
//! TIFF (Android; fallback on Windows and Linux) and the flattened composite
//! image of PSD/PSB files (Windows, Linux, Android). Output is PNG, scaled to
//! at most `max_pixels`, matching the macOS ImageIO path.

use std::io::Cursor;

use image::{
    imageops::FilterType, DynamicImage, ImageDecoder, ImageFormat, ImageReader, Limits,
    RgbaImage,
};

pub const MAX_INPUT_BYTES: usize = 64 * 1024 * 1024;
/// Largest source image decoded before scaling (RGBA, about 400 MB).
pub const MAX_SOURCE_PIXELS: u64 = 100_000_000;
pub const MAX_OUTPUT_BYTES: usize = 64 * 1024 * 1024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Tiff,
    Psd,
}

impl Kind {
    pub fn from_code(code: u32) -> Option<Self> {
        match code {
            1 => Some(Kind::Tiff),
            2 => Some(Kind::Psd),
            _ => None,
        }
    }
}

pub fn decode_preview(data: &[u8], kind: Kind, max_pixels: u64) -> Result<Vec<u8>, String> {
    if data.len() > MAX_INPUT_BYTES {
        return Err("input exceeds the size limit".into());
    }
    let image = match kind {
        Kind::Tiff => decode_tiff(data)?,
        Kind::Psd => decode_psd(data)?,
    };
    let image = scale(image, max_pixels.max(1));
    let mut png = Vec::new();
    DynamicImage::ImageRgba8(image)
        .write_to(&mut Cursor::new(&mut png), ImageFormat::Png)
        .map_err(|e| format!("PNG encoding failed: {e}"))?;
    if png.len() > MAX_OUTPUT_BYTES {
        return Err("preview exceeds the size limit".into());
    }
    Ok(png)
}

fn scale(image: RgbaImage, max_pixels: u64) -> RgbaImage {
    let (w, h) = image.dimensions();
    let pixels = w as u64 * h as u64;
    if pixels <= max_pixels {
        return image;
    }
    let factor = (max_pixels as f64 / pixels as f64).sqrt();
    let nw = ((w as f64 * factor).floor() as u32).max(1);
    let nh = ((h as f64 * factor).floor() as u32).max(1);
    image::imageops::resize(&image, nw, nh, FilterType::Triangle)
}

fn decode_tiff(data: &[u8]) -> Result<RgbaImage, String> {
    let mut reader = ImageReader::with_format(Cursor::new(data), ImageFormat::Tiff);
    let mut limits = Limits::default();
    limits.max_alloc = Some(MAX_SOURCE_PIXELS * 8);
    reader.limits(limits);
    let mut decoder = reader
        .into_decoder()
        .map_err(|e| format!("TIFF could not be read: {e}"))?;
    let (w, h) = decoder.dimensions();
    if w as u64 * h as u64 > MAX_SOURCE_PIXELS {
        return Err("TIFF dimensions exceed the limit".into());
    }
    let orientation = decoder.orientation().ok();
    let mut image =
        DynamicImage::from_decoder(decoder).map_err(|e| format!("TIFF could not be decoded: {e}"))?;
    if let Some(orientation) = orientation {
        image.apply_orientation(orientation);
    }
    Ok(image.into_rgba8())
}

struct Bytes<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Bytes<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8], String> {
        let end = self
            .pos
            .checked_add(n)
            .filter(|&end| end <= self.data.len())
            .ok_or("PSD is truncated")?;
        let slice = &self.data[self.pos..end];
        self.pos = end;
        Ok(slice)
    }
    fn u16(&mut self) -> Result<u16, String> {
        let b = self.take(2)?;
        Ok(u16::from_be_bytes([b[0], b[1]]))
    }
    fn u32(&mut self) -> Result<u32, String> {
        let b = self.take(4)?;
        Ok(u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
    }
    fn u64(&mut self) -> Result<u64, String> {
        let b = self.take(8)?;
        Ok(u64::from_be_bytes(b.try_into().unwrap()))
    }
    fn skip_section(&mut self, long: bool) -> Result<(), String> {
        let len = if long { self.u64()? } else { self.u32()? as u64 };
        self.take(usize::try_from(len).map_err(|_| "PSD section is too large")?)?;
        Ok(())
    }
}

/// Reads the merged image data section of a PSD (version 1) or PSB
/// (version 2). Layers are not composited; like ImageIO, the stored composite
/// is shown. Supports 8- and 16-bit grayscale, RGB and CMYK, raw or RLE.
fn decode_psd(data: &[u8]) -> Result<RgbaImage, String> {
    let mut r = Bytes { data, pos: 0 };
    if r.take(4)? != b"8BPS" {
        return Err("not a PSD file".into());
    }
    let version = r.u16()?;
    if version != 1 && version != 2 {
        return Err("unsupported PSD version".into());
    }
    let psb = version == 2;
    r.take(6)?;
    let channels = r.u16()? as usize;
    let height = r.u32()? as usize;
    let width = r.u32()? as usize;
    let depth = r.u16()?;
    let mode = r.u16()?;
    if width == 0 || height == 0 || channels == 0 || channels > 56 {
        return Err("invalid PSD header".into());
    }
    if (width as u64) * (height as u64) > MAX_SOURCE_PIXELS {
        return Err("PSD dimensions exceed the limit".into());
    }
    if depth != 8 && depth != 16 {
        return Err(format!("unsupported PSD bit depth {depth}"));
    }
    let color_channels = match mode {
        1 => 1, // grayscale
        3 => 3, // RGB
        4 => 4, // CMYK
        _ => return Err(format!("unsupported PSD color mode {mode}")),
    };
    if channels < color_channels {
        return Err("PSD has too few channels".into());
    }
    r.skip_section(false)?; // color mode data
    r.skip_section(false)?; // image resources
    r.skip_section(psb)?; // layer and mask information

    let compression = r.u16()?;
    let bytes_per_sample = (depth / 8) as usize;
    let row_bytes = width * bytes_per_sample;
    // Only the color channels and the first extra (alpha) channel are used.
    // Decode one row at a time directly into the output to avoid retaining
    // full-size channel planes alongside the RGBA image.
    let used = channels.min(color_channels + 1);
    let counts = match compression {
        0 => None,
        1 => {
            let entry_bytes = if psb { 4 } else { 2 };
            let table_bytes = height.checked_mul(channels)
                .and_then(|rows| rows.checked_mul(entry_bytes))
                .ok_or("PSD is too large")?;
            Some(r.take(table_bytes)?)
        }
        _ => return Err(format!("unsupported PSD compression {compression}")),
    };
    let mut image = RgbaImage::new(width as u32, height as u32);
    let mut row = Vec::new();
    for c in 0..used {
        for y in 0..height {
            let samples = if let Some(counts) = counts {
                let entry_bytes = if psb { 4 } else { 2 };
                let offset = (c * height + y) * entry_bytes;
                let count = if psb {
                    u32::from_be_bytes(counts[offset..offset + 4].try_into().unwrap()) as usize
                } else {
                    u16::from_be_bytes(counts[offset..offset + 2].try_into().unwrap()) as usize
                };
                row.clear();
                unpack_bits(r.take(count)?, row_bytes, &mut row)?;
                row.as_slice()
            } else {
                r.take(row_bytes)?
            };
            for x in 0..width {
                // The high byte is the 8-bit approximation of a 16-bit sample.
                let value = samples[x * bytes_per_sample];
                let px = image.get_pixel_mut(x as u32, y as u32);
                if c == color_channels {
                    px.0[3] = value;
                } else if color_channels == 1 {
                    px.0[..3].fill(value);
                } else if color_channels == 4 && c == 3 {
                    // PSD stores CMYK inverted. Approximate without a profile.
                    for component in &mut px.0[..3] {
                        *component = (*component as u32 * value as u32 / 255) as u8;
                    }
                } else {
                    px.0[c] = value;
                }
                if c == 0 {
                    px.0[3] = 255;
                }
            }
        }
    }
    Ok(image)
}

/// PackBits for one row; the row must expand to exactly `expected` bytes.
fn unpack_bits(input: &[u8], expected: usize, out: &mut Vec<u8>) -> Result<(), String> {
    let start = out.len();
    let mut i = 0;
    while i < input.len() && out.len() - start < expected {
        let n = input[i] as i8;
        i += 1;
        if n >= 0 {
            let count = n as usize + 1;
            let bytes = input.get(i..i + count).ok_or("PSD RLE is truncated")?;
            out.extend_from_slice(bytes);
            i += count;
        } else if n != -128 {
            let count = 1 - n as isize;
            let value = *input.get(i).ok_or("PSD RLE is truncated")?;
            out.extend(std::iter::repeat(value).take(count as usize));
            i += 1;
        }
    }
    if out.len() - start != expected {
        return Err("PSD RLE row has the wrong length".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn psd(width: u32, height: u32, mode: u16, channels: u16, rle: bool, planes: &[Vec<u8>]) -> Vec<u8> {
        let mut v = b"8BPS".to_vec();
        v.extend(1u16.to_be_bytes());
        v.extend([0; 6]);
        v.extend(channels.to_be_bytes());
        v.extend(height.to_be_bytes());
        v.extend(width.to_be_bytes());
        v.extend(8u16.to_be_bytes());
        v.extend(mode.to_be_bytes());
        v.extend([0; 12]); // three empty sections
        if rle {
            v.extend(1u16.to_be_bytes());
            let mut rows = Vec::new();
            for p in planes {
                for row in p.chunks(width as usize) {
                    let mut packed = vec![(row.len() - 1) as u8];
                    packed.extend_from_slice(row);
                    rows.push(packed);
                }
            }
            for row in &rows {
                v.extend((row.len() as u16).to_be_bytes());
            }
            for row in rows {
                v.extend(row);
            }
        } else {
            v.extend(0u16.to_be_bytes());
            for p in planes {
                v.extend(p);
            }
        }
        v
    }

    fn decode_png(png: &[u8]) -> RgbaImage {
        image::load_from_memory_with_format(png, ImageFormat::Png)
            .unwrap()
            .into_rgba8()
    }

    #[test]
    fn psd_rgb_raw_and_rle() {
        let planes = vec![vec![255, 0, 10, 20], vec![0, 255, 30, 40], vec![0, 0, 50, 60]];
        for rle in [false, true] {
            let png = decode_preview(&psd(2, 2, 3, 3, rle, &planes), Kind::Psd, 1000).unwrap();
            let img = decode_png(&png);
            assert_eq!(img.dimensions(), (2, 2));
            assert_eq!(img.get_pixel(0, 0).0, [255, 0, 0, 255]);
            assert_eq!(img.get_pixel(1, 1).0, [20, 40, 60, 255]);
        }
    }

    #[test]
    fn psd_alpha_grayscale_and_cmyk() {
        let gray = psd(1, 1, 1, 2, false, &[vec![77], vec![128]]);
        let img = decode_png(&decode_preview(&gray, Kind::Psd, 10).unwrap());
        assert_eq!(img.get_pixel(0, 0).0, [77, 77, 77, 128]);
        let cmyk = psd(1, 1, 4, 4, false, &[vec![255], vec![0], vec![255], vec![255]]);
        let img = decode_png(&decode_preview(&cmyk, Kind::Psd, 10).unwrap());
        assert_eq!(img.get_pixel(0, 0).0, [255, 0, 255, 255]);
    }

    #[test]
    fn psd_16_bit_rows_and_extra_channels() {
        // Two 16-bit pixels per channel; low bytes must not affect output.
        let planes = vec![
            vec![10, 99, 20, 88], vec![30, 77, 40, 66],
            vec![50, 55, 60, 44], vec![70, 33, 80, 22],
            vec![90, 11, 100, 0],
        ];
        for rle in [false, true] {
            // The fixture's width also controls its RLE row length.
            let mut data = psd(4, 1, 3, 5, rle, &planes);
            data[18..22].copy_from_slice(&2u32.to_be_bytes());
            data[22..24].copy_from_slice(&16u16.to_be_bytes());
            let img = decode_psd(&data).unwrap();
            assert_eq!(img.get_pixel(0, 0).0, [10, 30, 50, 70]);
            assert_eq!(img.get_pixel(1, 0).0, [20, 40, 60, 80]);
        }
    }

    #[test]
    fn psd_rle_rejects_overlong_row() {
        let mut data = psd(2, 1, 1, 1, true, &[vec![1, 2]]);
        // Change the PackBits literal run to three bytes.
        let last = data.len() - 3;
        data[last] = 2;
        data.push(3);
        data[last - 1] = 4;
        assert!(decode_psd(&data).is_err());
    }

    #[test]
    fn psd_rejects_malformed_input() {
        let planes = vec![vec![1, 2, 3, 4]; 3];
        let good = psd(2, 2, 3, 3, true, &planes);
        for len in [3, 20, 30, good.len() - 1] {
            assert!(decode_preview(&good[..len], Kind::Psd, 10).is_err());
        }
        let mut huge = good.clone();
        huge[14..18].copy_from_slice(&100_000u32.to_be_bytes());
        huge[18..22].copy_from_slice(&100_000u32.to_be_bytes());
        assert!(decode_preview(&huge, Kind::Psd, 10).is_err());
        assert!(decode_preview(b"not an image", Kind::Tiff, 10).is_err());
    }

    #[test]
    fn tiff_is_scaled_and_oriented() {
        let mut tiff = Vec::new();
        DynamicImage::ImageRgb8(image::RgbImage::from_fn(40, 20, |x, _| {
            image::Rgb([if x < 20 { 255 } else { 0 }, 0, 0])
        }))
        .write_to(&mut Cursor::new(&mut tiff), ImageFormat::Tiff)
        .unwrap();
        let img = decode_png(&decode_preview(&tiff, Kind::Tiff, 200).unwrap());
        assert_eq!(img.dimensions(), (20, 10));
        assert_eq!(img.get_pixel(0, 0).0, [255, 0, 0, 255]);
    }
}
