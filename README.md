# panel-spec

`terrazzo-works:plugin@1.0.0` —— Terrazzo Panel 的**契约层**（唯一事实来源）。

宿主（`panel-host`）、Rust/Go/TS 三套 SDK、CLI 与示例插件全部由本仓库的 WIT 和 manifest schema 派生，
任何语言绑定都**不允许**手写 `DisplayBlock` / `BadgeStatus` 定义。

## 目录结构

```
panel-spec/
├── wit/
│   └── panel-plugin.wit        # 组件模型接口：types + plugin world
├── manifest/
│   ├── plugin.schema.json      # plugin.json 的 JSON Schema (draft 2020-12)
│   └── examples/
│       └── gotify-inbox.plugin.json
├── scripts/
│   └── validate.sh             # jq + wasm-tools 校验（无额外依赖）
└── README.md
```

## 1. 组件模型（`wit/panel-plugin.wit`）

```wit
package terrazzo-works:plugin@1.0.0;

interface types {
    enum badge-status { ok, warn, error }

    record badge-view {
        status: badge-status,
        text: string,
    }

    variant display-block {
        text(string),
        %list(list<string>),
        badge(badge-view),
    }
}

interface plugin {
    use types.{display-block};
    fetch: func() -> list<display-block>;
}

world panel-plugin {
    import host;

    export plugin;
}
```

### `host` 能力面（插件可配置的前提）

插件要"可配置"就必须有受控的对外通道。原骨架 world 只有 export、没有任何 import，
插件既读不到配置、也拿不到凭据、更无法访问网络。因此在 `0.x` 阶段补上 `interface host`：

| 函数 | 作用 | 安全边界 |
| --- | --- | --- |
| `get-config()` | 返回解析后的**非敏感**配置（manifest `config` 默认值 + 用户设置） | 值全部由宿主提供，插件读不到任意文件 |
| `get-credential(key)` | 按 key 取凭据，值由宿主从 **OS keychain** 读取 | 只能拿到 manifest `credentials` 声明过的 key；插件不得持久化 |
| `http-get(url, headers)` | 受白名单限制的 HTTP GET | 宿主按 `base_url` 主机 + `allow_http_hosts` 做 allowlist，插件无法直连 socket |

> 经验：WIT 的 `variant` case **只允许一个 payload 类型**，`badge(badge-status, string)`
> 这种写法非法；多字段请用 `record`（本项目用 `badge-view`）。

- 包名与版本是强制的：`terrazzo-works:plugin@1.0.0`，对应 manifest 中的 `"api_version": "1.0"`。
- 插件**只导出** `plugin.fetch`，不导出任何构造函数或其他符号。
- `fetch` 每次调用必须自包含：宿主为每次调度新建 `Store`、执行一次 `fetch`、然后丢弃实例。
  插件不得依赖跨调用的进程内状态。
- 渲染语义由宿主定义，插件只返回数据：

| `display-block` | 语义 |
| --- | --- |
| `text(string)` | 单行/多行纯文本 |
| `%list(list<string>)` | 项目符号列表 |
| `badge(badge-view)` | 状态徽章 + 文案，颜色由宿主按 `badge-status` 决定 |

### 与指导书字面 WIT 的两处必要偏差

指导书给出的 WIT 片段在 `wasm-tools 1.2xx` 下无法解析，语义保持不变的前提下做了两处语法修正：

1. `list(list<string>)` → `%list(list<string>)`：`list` 是 WIT 保留关键字，变体 case 名需用 `%` 转义。
   转义后的 case 名字面量仍是 `list`，各语言绑定会按自身规则转义（Rust `List`、Go `List`、TS `list`）。
2. `badge(badge-status, string)` → `badge(badge-view)`：WIT 的 variant case 只允许**一个** payload 类型。
   新增 `record badge-view { status, text }` 承载同一对字段，避免退化为匿名 `tuple`，让 Go/TS/Rust 绑定都有具名字段。

校验命令：`wasm-tools component wit wit/panel-plugin.wit`（exit 0 即通过）。

## 2. 清单（`manifest/plugin.schema.json`）

`plugin.json` 必填字段：`id`、`name`、`version`、`api_version`、`entry`、`trigger`、`limits`。

| 字段 | 说明 |
| --- | --- |
| `id` | 反向域名，如 `works.terrazzo.gotify-inbox` |
| `version` | 语义化版本 |
| `api_version` | 固定 `"1.0"`（`const` 约束） |
| `entry` | 包内相对路径，必须指向 `.wasm`，禁止绝对路径与 `..` |
| `trigger` | `{"type":"interval","seconds":N}` 或 `{"type":"on_visible"}` |
| `limits` | `memory_mib`、`timeout_ms`、`fuel`，宿主据此设置 `StoreLimits` / fuel / epoch deadline |
| `credentials` | **仅声明**凭据键与展示信息，`additionalProperties: false` 使清单内无法写入凭据值 |

### 凭据边界

清单里只允许出现"需要什么"，不允许出现"值是什么"：

```json
{
  "credentials": [
    { "key": "gotify.token", "label": "Gotify Application Token", "secret": true, "required": true }
  ]
}
```

实际值由宿主从 OS keychain 读取，并通过 host function 交给插件；插件本身不得持久化凭据。

## 3. 校验

```bash
# 一次性校验 WIT + schema 不变量 + 所有示例清单
./scripts/validate.sh

# 单独校验 WIT 语法与 world 导出
wasm-tools component wit wit/panel-plugin.wit

# 单独校验 manifest JSON 合法性
jq . manifest/plugin.schema.json
```

完整的 JSON Schema 校验由 `panel-cli` 的 `panel validate` 提供（基于 `jsonschema` crate），
`scripts/validate.sh` 只覆盖宿主编译期依赖的不变量，便于在无网络环境与 CI 中快速回归。

## 4. 示例清单

```json
{
  "id": "works.terrazzo.gotify-inbox",
  "name": "Gotify Inbox",
  "version": "0.1.0",
  "api_version": "1.0",
  "entry": "plugin.wasm",
  "trigger": { "type": "interval", "seconds": 60 },
  "limits": { "memory_mib": 64, "timeout_ms": 5000, "fuel": 100000000 },
  "credentials": [
    { "key": "gotify.token", "label": "Gotify Application Token" }
  ]
}
```
