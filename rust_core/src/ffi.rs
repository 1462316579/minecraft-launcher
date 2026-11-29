//! FFI 桥接层：C ABI 接口，供 Flutter (dart:ffi) 调用

use std::cell::RefCell;
use std::ffi::CString;
use std::os::raw::c_char;
use std::path::Path;
use std::ptr;

use crate::download::download_file;
use crate::install::{install_version, load_launch_config};
use crate::version::{fetch_announcement, fetch_version_manifest};

/// 将 JSON 字符串转成 C 字符串，避免消息里出现 NUL 时跨 FFI panic
fn json_string(s: &str) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{\"error\":\"null byte in message\"}").unwrap())
        .into_raw()
}

thread_local! {
    static LAST_ERROR: RefCell<String> = RefCell::new(String::new());
}

fn set_last_error(message: impl AsRef<str>) {
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = message.as_ref().to_string();
    });
}

fn clear_last_error() {
    LAST_ERROR.with(|slot| slot.borrow_mut().clear());
}

/// 构造合法 JSON 错误消息（错误信息可能包含引号或换行）
fn json_error(message: &str) -> String {
    serde_json::to_string(&serde_json::json!({ "error": message }))
        .unwrap_or_else(|_| "{\"error\":\"failed to serialize error\"}".to_string())
}

/// 将 Rust 字符串转换为 C 字符串（调用方需用 free_string 释放）
#[no_mangle]
pub extern "C" fn mc_string_from_rust(s: *const c_char) -> *mut c_char {
    if s.is_null() {
        return ptr::null_mut();
    }
    let c_str = unsafe { std::ffi::CStr::from_ptr(s) };
    match c_str.to_str() {
        Ok(rust_str) => match CString::new(rust_str) {
            Ok(c_string) => c_string.into_raw(),
            Err(_) => ptr::null_mut(),
        },
        Err(_) => ptr::null_mut(),
    }
}

/// 释放由 mc_string_from_rust 分配的 C 字符串
#[no_mangle]
pub extern "C" fn mc_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe {
            let _ = CString::from_raw(s);
        }
    }
}

/// 获取版本清单 JSON 字符串
#[no_mangle]
pub extern "C" fn mc_fetch_version_manifest() -> *mut c_char {
    clear_last_error();
    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(_) => return json_string("{\"error\":\"failed to create runtime\"}"),
    };

    let result = rt.block_on(fetch_version_manifest());
    match result {
        Ok(manifest) => {
            let json = serde_json::to_string(&manifest).unwrap_or_default();
            json_string(&json)
        }
        Err(e) => {
            set_last_error(&e);
            json_string(&json_error(&e))
        }
    }
}

/// 下载文件
/// url: 下载地址
/// dest: 目标文件路径
/// 返回：下载字节数（失败返回负数，通过 mc_last_error 获取详情）
#[no_mangle]
pub extern "C" fn mc_download_file(url: *const c_char, dest: *const c_char) -> i64 {
    clear_last_error();
    if url.is_null() || dest.is_null() {
        set_last_error("参数不能为空");
        return -1;
    }

    let url_str = match unsafe { std::ffi::CStr::from_ptr(url) }.to_str() {
        Ok(s) => s,
        Err(_) => {
            set_last_error("URL 不是合法 UTF-8");
            return -1;
        }
    };
    let dest_str = match unsafe { std::ffi::CStr::from_ptr(dest) }.to_str() {
        Ok(s) => s,
        Err(_) => {
            set_last_error("目标路径不是合法 UTF-8");
            return -1;
        }
    };

    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(_) => {
            set_last_error("创建 Tokio runtime 失败");
            return -1;
        }
    };

    match rt.block_on(download_file(url_str, Path::new(dest_str))) {
        Ok(bytes) => bytes as i64,
        Err(e) => {
            set_last_error(&e);
            -1
        }
    }
}

/// 获取公告 JSON 字符串
/// cn: 1 使用中文源（Gitee），0 使用国际源（GitHub raw）
#[no_mangle]
pub extern "C" fn mc_fetch_announcement(cn: i32) -> *mut c_char {
    clear_last_error();
    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(_) => return json_string("{\"error\":\"failed to create runtime\"}"),
    };

    let result = rt.block_on(fetch_announcement(cn != 0));
    match result {
        Ok(announcement) => {
            let json = serde_json::to_string(&announcement).unwrap_or_default();
            json_string(&json)
        }
        Err(e) => {
            set_last_error(&e);
            json_string(&json_error(&e))
        }
    }
}

/// 安装版本：下载客户端、库和资源到 game_dir，进度写入 progress_file。
/// 阻塞直到完成；调用方应在后台 isolate 中使用。
#[no_mangle]
pub extern "C" fn mc_install_version(
    version_id: *const c_char,
    game_dir: *const c_char,
    progress_file: *const c_char,
) -> *mut c_char {
    clear_last_error();
    if version_id.is_null() || game_dir.is_null() || progress_file.is_null() {
        set_last_error("参数不能为空");
        return json_string(&json_error("参数不能为空"));
    }

    let version_id = c_str_to_rust(version_id);
    let game_dir = c_str_to_rust(game_dir);
    let progress_file = c_str_to_rust(progress_file);
    if version_id.is_empty() || game_dir.is_empty() || progress_file.is_empty() {
        set_last_error("版本 ID、游戏目录和进度文件路径不能为空");
        return json_string(&json_error(&last_error_message()));
    }

    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(_) => {
            set_last_error("创建 Tokio runtime 失败");
            return json_string(&json_error(&last_error_message()));
        }
    };

    match rt.block_on(install_version(
        &version_id,
        Path::new(&game_dir),
        Path::new(&progress_file),
    )) {
        Ok(result) => json_string(
            &serde_json::to_string(&result)
                .unwrap_or_else(|_| json_error("序列化安装结果失败")),
        ),
        Err(e) => {
            set_last_error(&e);
            json_string(&json_error(&e))
        }
    }
}

/// 获取上次错误信息（纯文本，供 UI 直接显示）
#[no_mangle]
pub extern "C" fn mc_last_error() -> *mut c_char {
    text_string(&last_error_message())
}

fn text_string(s: &str) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("包含 NUL 的文本无法返回").unwrap())
        .into_raw()
}

fn last_error_message() -> String {
    LAST_ERROR.with(|slot| {
        let message = slot.borrow();
        if message.is_empty() {
            "no error".to_string()
        } else {
            message.clone()
        }
    })
}

/// 版本号（纯文本，供 Dart 显示）
#[no_mangle]
pub extern "C" fn mc_version() -> *mut c_char {
    text_string(env!("CARGO_PKG_VERSION"))
}

/// 启动 Minecraft（阻塞调用，返回退出码；实际 UI 中应在 isolate 后台线程调用）
#[no_mangle]
pub extern "C" fn mc_launch(
    version_id: *const c_char,
    game_dir: *const c_char,
    auth_token: *const c_char,
    auth_uuid: *const c_char,
    user_name: *const c_char,
) -> i32 {
    clear_last_error();
    let version_id = c_str_to_rust(version_id);
    let game_dir = c_str_to_rust(game_dir);
    let auth_token = c_str_to_rust(auth_token);
    let auth_uuid = c_str_to_rust(auth_uuid);
    let user_name = c_str_to_rust(user_name);
    if version_id.is_empty() || game_dir.is_empty() {
        set_last_error("版本 ID 和游戏目录不能为空");
        return -1;
    }

    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(_) => {
            set_last_error("创建 Tokio runtime 失败");
            return -1;
        }
    };

    // 使用安装阶段生成的真实 classpath / 主类 / 游戏参数
    let installed = match load_launch_config(Path::new(&game_dir), &version_id) {
        Ok(config) => config,
        Err(e) => {
            set_last_error(&e);
            return -4;
        }
    };

    let config = crate::launch::LaunchConfig {
        version_id: version_id.clone(),
        version_name: version_id.clone(),
        game_dir: game_dir.clone(),
        assets_dir: format!("{}/assets", game_dir),
        asset_index_id: installed.asset_index_id,
        auth_access_token: auth_token,
        auth_uuid,
        auth_player_name: user_name,
        auth_user_type: "mojang".to_string(),
        main_class: installed.main_class,
        game_args: installed.game_args,
        jvm_args: installed.jvm_args,
        classpath: installed.classpath,
        natives_dir: installed.natives_dir,
        ..Default::default()
    };

    match rt.block_on(crate::launch::launch_minecraft(config)) {
        Ok(mut child) => match rt.block_on(child.wait()) {
            Ok(status) => status.code().unwrap_or(-1),
            Err(e) => {
                set_last_error(format!("等待游戏进程失败: {}", e));
                -2
            }
        },
        Err(e) => {
            set_last_error(e);
            -3
        }
    }
}

fn c_str_to_rust(s: *const c_char) -> String {
    if s.is_null() {
        return String::new();
    }
    unsafe { std::ffi::CStr::from_ptr(s) }
        .to_string_lossy()
        .into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_c_str_conversion() {
        let rust = CString::new("hello").unwrap();
        let ptr = rust.into_raw();
        let back = c_str_to_rust(ptr);
        assert_eq!(back, "hello");
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}
