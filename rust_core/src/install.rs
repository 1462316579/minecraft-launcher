//! 安装模块：下载版本 jar、库文件、资源索引与资源对象，并生成启动配置。
//! 进度写入 game_dir/install_progress.json，供 Flutter 侧轮询显示。

use crate::download::{unzip, verify_sha1};
use crate::version::{
    fetch_version_json, fetch_version_manifest, library_allowed, Library, VersionJson,
};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

const LIBRARY_BASE: &str = "https://libraries.minecraft.net/";
const RESOURCE_BASE: &str = "https://resources.download.minecraft.net/";

/// 写入启动配置，launch 模块会读取它来构建 classpath
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LaunchConfigFile {
    pub version_id: String,
    pub main_class: String,
    pub asset_index_id: String,
    pub classpath: Vec<String>,
    pub natives_dir: String,
    pub game_args: Vec<String>,
    pub jvm_args: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct InstallResult {
    pub version_id: String,
    pub libraries: usize,
    pub assets: usize,
}

#[derive(Debug, Clone, Serialize)]
struct Progress {
    stage: String,
    progress: u32,
    done: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

fn write_progress(path: &Path, stage: &str, progress: u32, done: bool, error: Option<&str>) {
    let data = Progress {
        stage: stage.to_string(),
        progress,
        done,
        error: error.map(|s| s.to_string()),
    };
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(json) = serde_json::to_vec(&data) {
        let _ = fs::write(path, json);
    }
}

#[derive(Debug, Clone, Deserialize)]
struct AssetIndexFile {
    objects: HashMap<String, AssetObject>,
}

#[derive(Debug, Clone, Deserialize)]
struct AssetObject {
    hash: String,
    size: u64,
}

#[derive(Debug, Clone)]
struct MavenCoords {
    artifact: String,
    version: String,
    classifier: Option<String>,
    relative_dir: PathBuf,
    fallback_url: String,
}

/// Maven 名称：`group:artifact:version[:classifier]`
fn parse_maven(name: &str) -> Option<MavenCoords> {
    let parts: Vec<&str> = name.split(':').collect();
    if !(3..=4).contains(&parts.len()) {
        return None;
    }
    let group_path = parts[0].replace('.', "/");
    let artifact = parts[1].to_string();
    let version = parts[2].to_string();
    let classifier = parts.get(3).map(|value| (*value).to_string());
    let file_name = match &classifier {
        Some(classifier) => format!("{}-{}-{}.jar", artifact, version, classifier),
        None => format!("{}-{}.jar", artifact, version),
    };
    let relative_dir = PathBuf::from(&group_path).join(&artifact).join(&version);
    let fallback_url = format!(
        "{}{}",
        LIBRARY_BASE,
        relative_dir.join(&file_name).to_string_lossy().replace('\\', "/")
    );
    Some(MavenCoords {
        artifact,
        version,
        classifier,
        relative_dir,
        fallback_url,
    })
}

/// 判断某个库是否提供 Linux natives，返回对应的 classifier
fn linux_native_classifier<'a>(coords: &'a MavenCoords, lib: &'a Library) -> Option<&'a str> {
    coords
        .classifier
        .as_deref()
        .filter(|classifier| classifier.starts_with("natives-linux"))
        .or_else(|| lib.natives.get("linux").map(String::as_str))
}

fn valid_sha1(hash: &str) -> bool {
    hash.len() == 40 && hash.bytes().all(|b| b.is_ascii_hexdigit())
}

fn positive_size(size: i64) -> Option<u64> {
    if size >= 0 {
        Some(size as u64)
    } else {
        None
    }
}

async fn download_verified(
    client: &reqwest::Client,
    url: &str,
    dest: &Path,
    expected_sha1: Option<&str>,
    expected_size: Option<u64>,
) -> Result<u64, String> {
    use tokio::io::AsyncWriteExt;

    if let Some(parent) = dest.parent() {
        tokio::fs::create_dir_all(parent)
            .await
            .map_err(|e| format!("创建目录失败: {}", e))?;
    }

    // 已存在且校验通过则跳过
    if dest.exists() {
        let len = dest.metadata().map(|m| m.len()).unwrap_or(0);
        let sha_ok = match expected_sha1 {
            Some(sha) => valid_sha1(sha) && verify_sha1(dest, sha).is_ok(),
            None => true,
        };
        let size_ok = expected_size.map_or(len > 0, |expected| len == expected);
        if sha_ok && size_ok {
            return Ok(len);
        }
    }

    let resp = client
        .get(url)
        .send()
        .await
        .map_err(|e| format!("下载请求失败 {}: {}", url, e))?
        .error_for_status()
        .map_err(|e| format!("HTTP 错误 {}: {}", url, e))?;

    let mut stream = resp.bytes_stream();
    let mut file = tokio::fs::File::create(dest)
        .await
        .map_err(|e| format!("创建文件失败: {}", e))?;
    let mut written = 0u64;
    while let Some(chunk) = stream.next().await {
        let chunk = chunk.map_err(|e| format!("读取流失败: {}", e))?;
        file.write_all(&chunk)
            .await
            .map_err(|e| format!("写入文件失败: {}", e))?;
        written += chunk.len() as u64;
    }
    drop(file);

    if let Some(expected) = expected_size {
        if written != expected {
            return Err(format!("文件大小不匹配: 期望 {}, 实际 {}", expected, written));
        }
    }
    if let Some(sha) = expected_sha1 {
        if valid_sha1(sha) {
            verify_sha1(dest, sha)?;
        }
    }
    Ok(written)
}

/// 从版本 JSON 提取游戏参数（跳过带规则的对象参数）
fn game_args_of(version: &VersionJson) -> Vec<String> {
    if let Some(arguments) = &version.arguments {
        if let Some(game) = arguments.get("game").and_then(|v| v.as_array()) {
            return game
                .iter()
                .filter_map(|v| v.as_str().map(|s| s.to_string()))
                .collect();
        }
    }
    if let Some(args) = &version.minecraft_arguments {
        return args.split_whitespace().map(|s| s.to_string()).collect();
    }
    Vec::new()
}

/// 读取安装时生成的启动配置
pub fn load_launch_config(game_dir: &Path, version_id: &str) -> Result<LaunchConfigFile, String> {
    let path = game_dir
        .join("versions")
        .join(version_id)
        .join("launch_config.json");
    let text = fs::read_to_string(&path)
        .map_err(|e| format!("读取启动配置失败 {}: {}", path.display(), e))?;
    serde_json::from_str(&text).map_err(|e| format!("解析启动配置失败: {}", e))
}

/// 安装指定版本：下载 jar / 库 / 资源，并写入启动配置
pub async fn install_version(
    version_id: &str,
    game_dir: &Path,
    progress_file: &Path,
) -> Result<InstallResult, String> {
    let fail = |stage: &str, p: u32, msg: String| -> String {
        write_progress(progress_file, stage, p, true, Some(&msg));
        msg
    };

    fs::create_dir_all(game_dir).map_err(|e| fail("准备目录", 0, e.to_string()))?;
    write_progress(progress_file, "准备目录", 0, false, None);

    // 1. 找到版本 JSON 的下载地址
    write_progress(progress_file, "获取版本清单", 2, false, None);
    let manifest = fetch_version_manifest()
        .await
        .map_err(|e| fail("获取版本清单", 2, e))?;
    let entry = manifest
        .versions
        .iter()
        .find(|v| v.id == version_id)
        .ok_or_else(|| fail("获取版本清单", 2, format!("未找到版本 {}", version_id)))?;
    let version_url = entry.url.clone();

    write_progress(progress_file, "获取版本信息", 5, false, None);
    let version: VersionJson = fetch_version_json(&version_url)
        .await
        .map_err(|e| fail("获取版本信息", 5, e))?;
    if version.inherits_from.is_some() {
        return Err(fail(
            "获取版本信息",
            5,
            "暂不支持带 inheritsFrom 的派生版本（如 Forge）".to_string(),
        ));
    }

    let version_dir = game_dir.join("versions").join(version_id);
    fs::create_dir_all(&version_dir).map_err(|e| fail("准备目录", 5, e.to_string()))?;
    let client = reqwest::Client::new();

    // 2. 客户端 jar
    write_progress(progress_file, "下载客户端", 10, false, None);
    let jar_path = version_dir.join(format!("{}.jar", version_id));
    download_verified(
        &client,
        &version.downloads.client.url,
        &jar_path,
        Some(&version.downloads.client.sha1),
        positive_size(version.downloads.client.size),
    )
    .await
    .map_err(|e| fail("下载客户端", 20, e))?;

    // 3. 库文件与 Linux natives
    write_progress(progress_file, "下载库文件", 20, false, None);
    let mut classpath = vec![jar_path.to_string_lossy().to_string()];
    let natives_dir = game_dir.join("natives").join(version_id);
    fs::create_dir_all(&natives_dir).map_err(|e| fail("准备目录", 20, e.to_string()))?;
    let mut downloaded_libs = 0usize;
    let total_libs = version.libraries.len().max(1);
    for (i, lib) in version.libraries.iter().enumerate() {
        if !library_allowed(lib, "linux") {
            continue;
        }
        let coords = match parse_maven(&lib.name) {
            Some(c) => c,
            None => continue,
        };

        let artifact_info = lib
            .downloads
            .as_ref()
            .and_then(|d| d.artifact.as_ref());

        // 1.20+ 的版本 JSON 直接用带 classifier 的 Maven 名表示 natives，
        // 这些 jar 不能进入 classpath；旧版本则使用 natives/classifiers 映射。
        let native_classifier = linux_native_classifier(&coords, lib);

        if native_classifier.is_none() && coords.classifier.is_none() {
            // 普通库进入 classpath。若版本 JSON 明确给出了 downloads 但没有 artifact，
            // 说明它只提供 natives，不应回退下载一个不存在的普通 jar。
            let dest = game_dir
                .join("libraries")
                .join(&coords.relative_dir)
                .join(format!("{}-{}.jar", coords.artifact, coords.version));
            let (url, sha, size) = match artifact_info {
                Some(info) => (
                    info.url.clone(),
                    Some(info.sha1.as_str()),
                    positive_size(info.size),
                ),
                None if lib.downloads.is_none() => (coords.fallback_url.clone(), None, None),
                None => {
                    write_progress(
                        progress_file,
                        "下载库文件",
                        20 + (i * 30 / total_libs) as u32,
                        false,
                        None,
                    );
                    continue;
                }
            };
            download_verified(&client, &url, &dest, sha, size)
                .await
                .map_err(|e| fail("下载库文件", 20, e))?;
            classpath.push(dest.to_string_lossy().to_string());
            downloaded_libs += 1;
        }

        // Linux natives 下载后解压到 natives_dir
        if let Some(native_key) = native_classifier {
            let classifier_info = artifact_info.or_else(|| {
                lib.downloads
                    .as_ref()
                    .and_then(|d| d.classifiers.get(native_key))
            });
            let native_name = format!(
                "{}-{}-{}.jar",
                coords.artifact, coords.version, native_key
            );
            let native_dest = game_dir
                .join("libraries")
                .join(&coords.relative_dir)
                .join(&native_name);
            let (url, sha, size) = match classifier_info {
                Some(info) => (
                    info.url.clone(),
                    Some(info.sha1.as_str()),
                    positive_size(info.size),
                ),
                None => (
                    format!(
                        "{}{}",
                        LIBRARY_BASE,
                        coords
                            .relative_dir
                            .join(&native_name)
                            .to_string_lossy()
                            .replace('\\', "/")
                    ),
                    None,
                    None,
                ),
            };
            download_verified(&client, &url, &native_dest, sha, size)
                .await
                .map_err(|e| fail("下载库文件", 20, e))?;

            let marker = natives_dir.join(format!(".{}.extracted", native_name));
            if !marker.exists() {
                unzip(&native_dest, &natives_dir)
                    .map_err(|e| fail("解压 natives", 20, e))?;
                let marker_value = sha.unwrap_or("downloaded");
                fs::write(&marker, marker_value)
                    .map_err(|e| fail("解压 natives", 20, e.to_string()))?;
            }
            downloaded_libs += 1;
        }

        if i % 5 == 0 {
            write_progress(
                progress_file,
                "下载库文件",
                20 + (i * 30 / total_libs) as u32,
                false,
                None,
            );
        }
    }

    // 4. 资源索引
    write_progress(progress_file, "下载资源索引", 50, false, None);
    let index_id = &version.asset_index.id;
    let index_path = game_dir
        .join("assets")
        .join("indexes")
        .join(format!("{}.json", index_id));
    download_verified(
        &client,
        &version.asset_index.url,
        &index_path,
        Some(&version.asset_index.sha1),
        positive_size(version.asset_index.size),
    )
    .await
    .map_err(|e| fail("下载资源索引", 50, e))?;
    let index_text = fs::read_to_string(&index_path)
        .map_err(|e| fail("下载资源索引", 50, e.to_string()))?;
    let index: AssetIndexFile =
        serde_json::from_str(&index_text).map_err(|e| fail("下载资源索引", 50, e.to_string()))?;
    let asset_count = index.objects.len();

    // 5. 资源对象（并发下载，跳过已存在且大小正确的文件）
    write_progress(progress_file, "下载资源", 55, false, None);
    let total_assets = asset_count.max(1);
    let completed = Arc::new(AtomicUsize::new(0));
    let game_dir_buf = game_dir.to_path_buf();
    let progress_buf = progress_file.to_path_buf();
    let mut stream = futures_util::stream::iter(index.objects.into_iter().map(
        move |(_name, obj)| {
            let client = client.clone();
            let game_dir = game_dir_buf.clone();
            let progress_file = progress_buf.clone();
            let completed = completed.clone();
            async move {
                if !valid_sha1(&obj.hash) {
                    return Err(format!("资源 hash 无效: {}", obj.hash));
                }
                let dest = game_dir
                    .join("assets")
                    .join("objects")
                    .join(&obj.hash[..2])
                    .join(&obj.hash);
                let url = format!("{}{}/{}", RESOURCE_BASE, &obj.hash[..2], obj.hash);
                download_verified(&client, &url, &dest, Some(&obj.hash), Some(obj.size)).await?;
                let n = completed.fetch_add(1, Ordering::Relaxed) + 1;
                if n % 25 == 0 || n == total_assets {
                    write_progress(
                        &progress_file,
                        "下载资源",
                        55 + (n * 40 / total_assets) as u32,
                        false,
                        None,
                    );
                }
                Ok::<(), String>(())
            }
        },
    ))
    .buffer_unordered(16);

    while let Some(result) = stream.next().await {
        result.map_err(|e| fail("下载资源", 60, e))?;
    }

    // 6. 写入启动配置
    let config = LaunchConfigFile {
        version_id: version_id.to_string(),
        main_class: version.main_class.clone(),
        asset_index_id: index_id.clone(),
        classpath,
        natives_dir: natives_dir.to_string_lossy().to_string(),
        game_args: game_args_of(&version),
        jvm_args: vec!["-Xmx2G".to_string(), "-Xms256M".to_string()],
    };
    let config_path = version_dir.join("launch_config.json");
    let json =
        serde_json::to_string_pretty(&config).map_err(|e| fail("写入启动配置", 95, e.to_string()))?;
    fs::write(&config_path, json).map_err(|e| fail("写入启动配置", 95, e.to_string()))?;

    write_progress(progress_file, "安装完成", 100, true, None);
    Ok(InstallResult {
        version_id: version_id.to_string(),
        libraries: downloaded_libs,
        assets: asset_count,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_maven_with_classifier() {
        let coords = parse_maven("org.lwjgl:lwjgl:3.3.1:natives-linux").unwrap();
        assert!(coords.fallback_url.contains("/org/lwjgl/lwjgl/3.3.1/"));
        assert_eq!(coords.artifact, "lwjgl");
        assert_eq!(coords.version, "3.3.1");
        assert!(coords.fallback_url.ends_with("lwjgl-3.3.1-natives-linux.jar"));
    }

    #[test]
    fn test_valid_sha1() {
        assert!(valid_sha1("0123456789abcdef0123456789abcdef01234567"));
        assert!(!valid_sha1("abc"));
    }

    #[test]
    fn test_linux_native_classifier() {
        let mut lib = Library {
            name: "org.lwjgl:lwjgl:3.3.1:natives-linux".to_string(),
            downloads: None,
            rules: vec![],
            natives: HashMap::new(),
        };
        let coords = parse_maven(&lib.name).unwrap();
        assert_eq!(
            linux_native_classifier(&coords, &lib),
            Some("natives-linux")
        );

        lib.name = "org.lwjgl:lwjgl:3.3.1".to_string();
        lib.natives
            .insert("linux".to_string(), "natives-linux".to_string());
        let coords = parse_maven(&lib.name).unwrap();
        assert_eq!(
            linux_native_classifier(&coords, &lib),
            Some("natives-linux")
        );
    }
}
