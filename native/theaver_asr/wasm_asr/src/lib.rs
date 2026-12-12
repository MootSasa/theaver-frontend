//! WebAssembly exports for `tinyasr` used by `web/theaver_asr_worker.js`.
#![allow(unsafe_code)]

pub use tinyasr;

#[unsafe(no_mangle)]
pub extern "C" fn tinyasr_alloc(n: usize) -> *mut u8 {
    let layout = core::alloc::Layout::from_size_align(n.max(1), 16).unwrap();
    unsafe { std::alloc::alloc(layout) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn tinyasr_dealloc(p: *mut u8, n: usize) {
    let layout = core::alloc::Layout::from_size_align(n.max(1), 16).unwrap();
    unsafe { std::alloc::dealloc(p, layout) }
}

#[link(wasm_import_module = "env")]
unsafe extern "C" {
    fn now() -> f64;
}

extern "C" fn host_clock() -> f64 {
    unsafe { now() }
}

#[unsafe(no_mangle)]
pub extern "C" fn tinyasr_clock() -> extern "C" fn() -> f64 {
    host_clock
}
