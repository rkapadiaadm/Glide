use glide_accel::{hash_luma_tiles, top_k_cosine};
use std::time::Instant;

fn percentile(sorted: &[f64], p: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len() - 1) as f64 * p).round() as usize;
    sorted[idx.min(sorted.len() - 1)]
}

fn main() {
    // 1. 1080p incremental screen tile hashing benchmark (64x64 tiles, 50 warm runs)
    let width = 1920usize;
    let height = 1080usize;
    let frame = vec![128u8; width * height];
    let _warmup = hash_luma_tiles(&frame, width, height, 64);

    let mut tile_samples = Vec::with_capacity(50);
    for _ in 0..50 {
        let t0 = Instant::now();
        let hashes = hash_luma_tiles(&frame, width, height, 64);
        std::hint::black_box(&hashes);
        tile_samples.push(t0.elapsed().as_secs_f64() * 1000.0);
    }
    tile_samples.sort_by(|a, b| a.total_cmp(b));

    // 2. 10,000 x 128-dim Float32 cosine similarity top-10 retrieval (25 warm runs)
    let dims = 128usize;
    let count = 10_000usize;
    let mut corpus = vec![0.01f32; dims * count];
    for i in 0..count {
        corpus[i * dims + (i % dims)] = 1.0;
    }
    let mut query = vec![0.01f32; dims];
    query[7] = 1.0;
    let _warmup2 = top_k_cosine(&query, &corpus, dims, 10);

    let mut vec_samples = Vec::with_capacity(25);
    for _ in 0..25 {
        let t0 = Instant::now();
        let hits = top_k_cosine(&query, &corpus, dims, 10);
        std::hint::black_box(&hits);
        vec_samples.push(t0.elapsed().as_secs_f64() * 1000.0);
    }
    vec_samples.sort_by(|a, b| a.total_cmp(b));

    println!("# Rust Accelerator Kernel Benchmark (`native/glide-accel`)\n");
    println!("| Workload | Runs | p50 (ms) | p95 (ms) | p99 (ms) |");
    println!("|---|---|---|---|---|");
    println!(
        "| 1080p (1920x1080) 64x64 Tile Hashing | {} | {:.3} | {:.3} | {:.3} |",
        tile_samples.len(),
        percentile(&tile_samples, 0.50),
        percentile(&tile_samples, 0.95),
        percentile(&tile_samples, 0.99)
    );
    println!(
        "| 10,000 x 128-dim Float32 Cosine Top-10 | {} | {:.3} | {:.3} | {:.3} |",
        vec_samples.len(),
        percentile(&vec_samples, 0.50),
        percentile(&vec_samples, 0.95),
        percentile(&vec_samples, 0.99)
    );
}
