//! Bounded preview decoding for formats that some platforms cannot decode:
//! TIFF (Android; fallback on Windows and Linux) and the flattened composite
//! image of PSD/PSB files (Windows, Linux, Android). Output is PNG, scaled to
//! at most `max_pixels`, matching the macOS ImageIO path.

use std::io::Cursor;

use image::{
    imageops::FilterType, DynamicImage, ImageDecoder, ImageFormat, ImageReader, Limits, RgbaImage,
};

pub const MAX_INPUT_BYTES: usize = 64 * 1024 * 1024;
/// Largest source image decoded before scaling (RGBA, about 400 MB).
pub const MAX_SOURCE_PIXELS: u64 = 100_000_000;
pub const MAX_OUTPUT_BYTES: usize = 64 * 1024 * 1024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Tiff,
    Psd,
    Avif,
}

impl Kind {
    pub fn from_code(code: u32) -> Option<Self> {
        match code {
            1 => Some(Kind::Tiff),
            2 => Some(Kind::Psd),
            3 => Some(Kind::Avif),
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
        Kind::Avif => decode_avif(data)?,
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
    let nw = ((w as f64 * factor).floor() as u32)
        .max(1)
        .min(max_pixels.min(u32::MAX as u64) as u32);
    let nh = ((h as f64 * factor).floor() as u32)
        .max(1)
        .min((max_pixels / nw as u64).min(u32::MAX as u64) as u32);
    image::imageops::resize(&image, nw, nh, FilterType::Triangle)
}

// libavif retains decoded planes until the decoder is destroyed.
fn decode_avif(data: &[u8]) -> Result<RgbaImage, String> {
    use libavif_sys as avif;
    struct Decoder(*mut avif::avifDecoder);
    impl Drop for Decoder {
        fn drop(&mut self) {
            unsafe { avif::avifDecoderDestroy(self.0) }
        }
    }
    fn check(result: avif::avifResult) -> Result<(), String> {
        if result == avif::AVIF_RESULT_OK {
            Ok(())
        } else {
            let message = unsafe { std::ffi::CStr::from_ptr(avif::avifResultToString(result)) };
            Err(format!(
                "AVIF could not be decoded: {}",
                message.to_string_lossy()
            ))
        }
    }
    unsafe {
        let ptr = avif::avifDecoderCreate();
        if ptr.is_null() {
            return Err("AVIF decoder allocation failed".into());
        }
        let decoder = Decoder(ptr);
        (*decoder.0).maxThreads = 1;
        // AV1 may retain multiple planes in addition to the RGBA output.
        #[cfg(any(target_os = "android", target_os = "ios"))]
        const MAX_AVIF_PIXELS: u32 = 24_000_000;
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        const MAX_AVIF_PIXELS: u32 = 40_000_000;
        (*decoder.0).imageSizeLimit = MAX_AVIF_PIXELS;
        (*decoder.0).imageDimensionLimit = 12_288;
        (*decoder.0).imageCountLimit = 1;
        check(avif::avifDecoderSetSource(
            decoder.0,
            avif::AVIF_DECODER_SOURCE_PRIMARY_ITEM,
        ))?;
        check(avif::avifDecoderSetIOMemory(
            decoder.0,
            data.as_ptr(),
            data.len(),
        ))?;
        check(avif::avifDecoderParse(decoder.0))?;
        if (*decoder.0).imageSequenceTrackPresent != 0 {
            return Err("AVIF sequences are unsupported".into());
        }
        let img = (*decoder.0).image;
        if img.is_null()
            || (*img).width == 0
            || (*img).height == 0
            || u64::from((*img).width) * u64::from((*img).height) > u64::from(MAX_AVIF_PIXELS)
        {
            return Err("AVIF dimensions exceed the limit".into());
        }
        if (*img).depth != 8 && (*img).depth != 10 {
            return Err("unsupported AVIF bit depth".into());
        }
        if u32::from((*img).transferCharacteristics) == avif::AVIF_TRANSFER_CHARACTERISTICS_PQ
            || u32::from((*img).transferCharacteristics) == avif::AVIF_TRANSFER_CHARACTERISTICS_HLG
        {
            return Err("HDR AVIF is unsupported".into());
        }
        let flags = (*img).transformFlags;
        if flags & avif::AVIF_TRANSFORM_CLAP != 0 {
            return Err("AVIF clean aperture is unsupported".into());
        }
        check(avif::avifDecoderNextImage(decoder.0))?;
        // The coded image can specify values that differ from its container.
        if (*img).depth != 8 && (*img).depth != 10 {
            return Err("unsupported AVIF bit depth".into());
        }
        if matches!(
            u32::from((*img).transferCharacteristics),
            avif::AVIF_TRANSFER_CHARACTERISTICS_PQ | avif::AVIF_TRANSFER_CHARACTERISTICS_HLG
        ) {
            return Err("HDR AVIF is unsupported".into());
        }
        let mut rgb = avif::avifRGBImage::default();
        avif::avifRGBImageSetDefaults(&mut rgb, img);
        rgb.depth = 8;
        rgb.format = avif::AVIF_RGB_FORMAT_RGBA;
        rgb.maxThreads = 1;
        let mut result = RgbaImage::new((*img).width, (*img).height);
        rgb.pixels = result.as_mut_ptr();
        rgb.rowBytes = (*img)
            .width
            .checked_mul(4)
            .ok_or("AVIF dimensions exceed the limit")?;
        check(avif::avifImageYUVToRGB(img, &mut rgb))?;
        let angle = (*img).irot.angle;
        let axis = (*img).imir.axis;
        let mut exif_orientation = 1;
        if flags & (avif::AVIF_TRANSFORM_IROT | avif::AVIF_TRANSFORM_IMIR) == 0
            && !(*img).exif.data.is_null()
        {
            let mut offset = 0usize;
            if avif::avifGetExifOrientationOffset((*img).exif.data, (*img).exif.size, &mut offset)
                == avif::AVIF_RESULT_OK
                && offset < (*img).exif.size
            {
                exif_orientation = *(*img).exif.data.add(offset);
            }
        }
        drop(decoder);
        if flags & avif::AVIF_TRANSFORM_IROT != 0 {
            result = match angle {
                0 => result,
                1 => image::imageops::rotate270(&result),
                2 => image::imageops::rotate180(&result),
                3 => image::imageops::rotate90(&result),
                _ => return Err("invalid AVIF rotation".into()),
            };
        }
        if flags & avif::AVIF_TRANSFORM_IMIR != 0 {
            result = match axis {
                0 => image::imageops::flip_vertical(&result),
                1 => image::imageops::flip_horizontal(&result),
                _ => return Err("invalid AVIF mirror".into()),
            };
        }
        // Container transforms take precedence over the Exif orientation.
        result = match exif_orientation {
            2 => image::imageops::flip_horizontal(&result),
            3 => image::imageops::rotate180(&result),
            4 => image::imageops::flip_vertical(&result),
            5 => image::imageops::flip_horizontal(&image::imageops::rotate90(&result)),
            6 => image::imageops::rotate90(&result),
            7 => image::imageops::flip_horizontal(&image::imageops::rotate270(&result)),
            8 => image::imageops::rotate270(&result),
            _ => result,
        };
        Ok(result)
    }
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
    let mut image = DynamicImage::from_decoder(decoder)
        .map_err(|e| format!("TIFF could not be decoded: {e}"))?;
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
        let len = if long {
            self.u64()?
        } else {
            self.u32()? as u64
        };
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
            let table_bytes = height
                .checked_mul(channels)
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

    fn psd(
        width: u32,
        height: u32,
        mode: u16,
        channels: u16,
        rle: bool,
        planes: &[Vec<u8>],
    ) -> Vec<u8> {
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
    fn avif_alpha_and_rotation() {
        // Generate a real AVIF in memory so the alpha plane and
        // container transformation are exercised together.
        use libavif_sys as avif;
        unsafe {
            let source = avif::avifImageCreate(4, 2, 8, avif::AVIF_PIXEL_FORMAT_YUV444);
            assert!(!source.is_null());
            let mut rgb = avif::avifRGBImage::default();
            avif::avifRGBImageSetDefaults(&mut rgb, source);
            rgb.depth = 8;
            rgb.format = avif::AVIF_RGB_FORMAT_RGBA;
            let mut pixels = vec![255u8; 4 * 2 * 4];
            for (i, p) in pixels.chunks_exact_mut(4).enumerate() {
                p.copy_from_slice(if i < 4 {
                    &[255, 0, 0, 80]
                } else {
                    &[0, 0, 255, 80]
                });
            }
            rgb.pixels = pixels.as_mut_ptr();
            rgb.rowBytes = 16;
            assert_eq!(avif::avifImageRGBToYUV(source, &rgb), avif::AVIF_RESULT_OK);
            (*source).transformFlags = avif::AVIF_TRANSFORM_IROT | avif::AVIF_TRANSFORM_IMIR;
            (*source).irot.angle = 1;
            (*source).imir.axis = 1;
            let encoder = avif::avifEncoderCreate();
            assert!(!encoder.is_null());
            let mut data = avif::avifRWData::default();
            assert_eq!(
                avif::avifEncoderWrite(encoder, source, &mut data),
                avif::AVIF_RESULT_OK
            );
            let bytes = std::slice::from_raw_parts(data.data, data.size);
            let img = decode_png(&decode_preview(bytes, Kind::Avif, 100).unwrap());
            assert_eq!(img.dimensions(), (2, 4));
            assert!((i32::from(img.get_pixel(0, 0).0[3]) - 80).abs() <= 3);
            let left = img.get_pixel(0, 0).0;
            let right = img.get_pixel(1, 0).0;
            assert!(left[2] > left[0] && right[0] > right[2]);
            avif::avifRWDataFree(&mut data);
            avif::avifEncoderDestroy(encoder);
            avif::avifImageDestroy(source);
        }
    }

    #[test]
    fn avif_rejects_sequences_and_hdr() {
        use libavif_sys as avif;
        unsafe {
            let image = avif::avifImageCreate(4, 2, 8, avif::AVIF_PIXEL_FORMAT_YUV444);
            assert!(!image.is_null());
            let mut rgb = avif::avifRGBImage::default();
            avif::avifRGBImageSetDefaults(&mut rgb, image);
            rgb.format = avif::AVIF_RGB_FORMAT_RGBA;
            let mut pixels = [127u8; 32];
            rgb.pixels = pixels.as_mut_ptr();
            rgb.rowBytes = 16;
            assert_eq!(avif::avifImageRGBToYUV(image, &rgb), avif::AVIF_RESULT_OK);
            for sequence in [true, false] {
                let encoder = avif::avifEncoderCreate();
                assert!(!encoder.is_null());
                let mut data = avif::avifRWData::default();
                if sequence {
                    for _ in 0..2 {
                        assert_eq!(
                            avif::avifEncoderAddImage(
                                encoder,
                                image,
                                1,
                                avif::AVIF_ADD_IMAGE_FLAG_NONE
                            ),
                            avif::AVIF_RESULT_OK
                        );
                    }
                    assert_eq!(
                        avif::avifEncoderFinish(encoder, &mut data),
                        avif::AVIF_RESULT_OK
                    );
                } else {
                    (*image).transferCharacteristics = avif::AVIF_TRANSFER_CHARACTERISTICS_PQ as _;
                    assert_eq!(
                        avif::avifEncoderWrite(encoder, image, &mut data),
                        avif::AVIF_RESULT_OK
                    );
                }
                let bytes = std::slice::from_raw_parts(data.data, data.size);
                let result = decode_preview(bytes, Kind::Avif, 100);
                avif::avifRWDataFree(&mut data);
                avif::avifEncoderDestroy(encoder);
                assert!(result.is_err());
            }
            avif::avifImageDestroy(image);
        }
    }

    #[test]
    fn avif_decodes_and_obeys_limits() {
        let bytes = include_bytes!("../tests/fixtures/avif/colors.avif");
        let img = decode_png(&decode_preview(bytes, Kind::Avif, 100).unwrap());
        assert_eq!(img.dimensions(), (4, 2));
        let ten_bit = include_bytes!("../tests/fixtures/avif/colors-10bit.avif");
        assert_eq!(
            decode_png(&decode_preview(ten_bit, Kind::Avif, 100).unwrap()).dimensions(),
            (4, 2)
        );
        assert_eq!(img.get_pixel(0, 0).0[3], 255);
        let scaled = decode_png(&decode_preview(bytes, Kind::Avif, 2).unwrap());
        assert!(u64::from(scaled.width()) * u64::from(scaled.height()) <= 2);
        assert!(decode_preview(&bytes[..bytes.len() / 2], Kind::Avif, 100).is_err());
        assert_eq!(Kind::from_code(3), Some(Kind::Avif));
    }

    #[test]
    fn psd_rgb_raw_and_rle() {
        let planes = vec![
            vec![255, 0, 10, 20],
            vec![0, 255, 30, 40],
            vec![0, 0, 50, 60],
        ];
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
        let cmyk = psd(
            1,
            1,
            4,
            4,
            false,
            &[vec![255], vec![0], vec![255], vec![255]],
        );
        let img = decode_png(&decode_preview(&cmyk, Kind::Psd, 10).unwrap());
        assert_eq!(img.get_pixel(0, 0).0, [255, 0, 255, 255]);
    }

    #[test]
    fn psd_16_bit_rows_and_extra_channels() {
        // Two 16-bit pixels per channel; low bytes must not affect output.
        let planes = vec![
            vec![10, 99, 20, 88],
            vec![30, 77, 40, 66],
            vec![50, 55, 60, 44],
            vec![70, 33, 80, 22],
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
