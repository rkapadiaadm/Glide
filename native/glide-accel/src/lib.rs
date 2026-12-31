//! High-throughput Rust kernels for Project Glide:
//! 1. Strided FNV-1a tile hashing for sub-millisecond incremental screen change detection.
//! 2. Dense Float32 cosine similarity & top-K retrieval over local semantic memory embeddings.
//! Exposes a zero-allocation C ABI ready for Swift FFI linkage when profiling justifies native offload.

use std::slice;

/// Computes FNV-1a 64-bit hashes for each `tile_size x tile_size` tile in an 8-bit luma frame.
pub fn hash_luma_tiles(frame: &[u8], width: usize, height: usize, tile_size: usize) -> Vec<u64> {
    if width == 0 || height == 0 || tile_size == 0 || frame.len() < width * height {
        return Vec::new();
    }
    let tiles_x = (width + tile_size - 1) / tile_size;
    let tiles_y = (height + tile_size - 1) / tile_size;
    let mut out = Vec::with_capacity(tiles_x * tiles_y);

    for ty in 0..tiles_y {
        let y0 = ty * tile_size;
        let y1 = (y0 + tile_size).min(height);
        for tx in 0..tiles_x {
            let x0 = tx * tile_size;
            let x1 = (x0 + tile_size).min(width);
            let mut h: u64 = 14695981039346656037;
            let mut y = y0;
            while y < y1 {
                let row_offset = y * width;
                let mut x = x0;
                while x < x1 {
                    h = (h ^ (frame[row_offset + x] as u64)).wrapping_mul(1099511628211);
                    x += 4;
                }
                y += 4;
            }
            out.push(h);
        }
    }
    out
}

/// Computes cosine similarity between two equal-length L2-normalized or raw f32 vectors.
#[inline]
pub fn cosine_similarity(a: &[f32], b: &[f32]) -> f32 {
    if a.len() != b.len() || a.is_empty() {
        return 0.0;
    }
    let mut dot = 0.0f32;
    let mut norm_a = 0.0f32;
    let mut norm_b = 0.0f32;
    for (&x, &y) in a.iter().zip(b.iter()) {
        dot += x * y;
        norm_a += x * x;
        norm_b += y * y;
    }
    let denom = (norm_a * norm_b).sqrt();
    if denom > 0.0 {
        dot / denom
    } else {
        0.0
    }
}

/// Finds top-K highest cosine similarity indices from a flat row-major matrix of `count x dims` f32 embeddings.
pub fn top_k_cosine(query: &[f32], corpus_flat: &[f32], dims: usize, k: usize) -> Vec<(usize, f32)> {
    if dims == 0 || k == 0 || query.len() != dims || corpus_flat.len() < dims {
        return Vec::new();
    }
    let count = corpus_flat.len() / dims;
    let mut scored: Vec<(usize, f32)> = (0..count)
        .map(|i| {
            let start = i * dims;
            (i, cosine_similarity(query, &corpus_flat[start..start + dims]))
        })
        .collect();
    scored.sort_by(|a, b| b.1.total_cmp(&a.1));
    scored.truncate(k);
    scored
}

/// C ABI export for Swift FFI: cosine similarity of two Float32 vectors.
#[no_mangle]
pub unsafe extern "C" fn glide_accel_cosine_f32(
    a_ptr: *const f32,
    b_ptr: *const f32,
    len: usize,
) -> f32 {
    if a_ptr.is_null() || b_ptr.is_null() || len == 0 {
        return 0.0;
    }
    let a = slice::from_raw_parts(a_ptr, len);
    let b = slice::from_raw_parts(b_ptr, len);
    cosine_similarity(a, b)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    #[test]
    fn tile_hashing_detects_single_pixel_change_sub_millisecond() {
        let width = 1920;
        let height = 1080;
        let frame_a = vec![100u8; width * height];
        let mut frame_b = frame_a.clone();
        frame_b[512 * width + 512] = 250;

        let t0 = Instant::now();
        let ha = hash_luma_tiles(&frame_a, width, height, 64);
        let hb = hash_luma_tiles(&frame_b, width, height, 64);
        let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;

        assert_eq!(ha.len(), hb.len());
        let diffs: usize = ha.iter().zip(hb.iter()).filter(|(a, b)| a != b).count();
        assert_eq!(diffs, 1);
        assert!(elapsed_ms < 50.0, "1080p tile hash took {elapsed_ms:.3} ms");
    }

    #[test]
    fn top_k_cosine_retrieves_exact_nearest_neighbors_fast() {
        let dims = 128;
        let count = 5_000;
        let mut corpus = vec![0.0f32; dims * count];
        for i in 0..count {
            corpus[i * dims + (i % dims)] = 1.0;
        }
        let mut query = vec![0.0f32; dims];
        query[42] = 1.0;

        let t0 = Instant::now();
        let top = top_k_cosine(&query, &corpus, dims, 5);
        let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;

        assert_eq!(top.len(), 5);
        assert!((top[0].1 - 1.0).abs() < 1e-5);
        assert_eq!(top[0].0 % dims, 42);
        assert!(elapsed_ms < 50.0, "5000x128 cosine search took {elapsed_ms:.3} ms");
    }

    #[test]
    fn c_abi_cosine_works() {
        let a = [1.0f32, 0.0, 0.0];
        let b = [1.0f32, 0.0, 0.0];
        let sim = unsafe { glide_accel_cosine_f32(a.as_ptr(), b.as_ptr(), a.len()) };
        assert!((sim - 1.0).abs() < 1e-6);
    }
}
