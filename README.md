# コトノコ (Kotonoko)

コトノコ (言の庫, Kotonoko) は、macOS 上で動作する EPWING 辞書ビューアです。
本リポジトリは、最近の macOS および Apple Silicon (M1/M2/M3/M4) / Intel 環境に対応させた修正版フォークです。

オリジナルは[こちら](https://github.com/attgm/kotonoko)
---

## 修正点および変更内容

### 1. 最新 macOS および Apple Silicon (arm64 & x86_64) 対応
- Universal Binary (arm64 および x86_64) に対応。
- Xcode 15/16 形式のビルド設定への適合。

### 2. EPWING 解析ライブラリ (eblib) の修正
- **EPWING カタログ構造体定数の復元**: `eblib` 内の定数不整合を修復し、EPWING 辞書の検索インデックスが読み込めない不具合を修正。
- **EBZIP 圧縮インデックス読み込み時のバッファオーバーフロー修正**: `zio.c` におけるローカルバッファ溢れ (`__stack_chk_fail` / SIGABRT) を修復。

### 3. アプリケーション動作および GUI の改善
- **本文表示処理の修復**: 単語選択時に本文テキストが除外され空白表示になる問題を修正。
- **辞書 ID 識別ロジックの修正**: 辞書セット設定やクイックタブで辞書が認識されない問題を修正。
- **ディレクトリ走査の最適化**: `isEPWINGDirectory:` による事前チェック、パッケージ (`.app`, `.framework` 等) およびシンボリックリンクのスキップ処理を追加し、フォルダ追加・削除時のクラッシュを防止。
- **KVO 通知種別の正規化**: 配列変更通知の種別（削除時の `NSKeyValueChangeRemoval`）を修正。

### 4. ダークモード対応
- **文字色の自動補正**: 本文・見出し・キーワード・リンクなどの色設定は，ライトモードでは設定どおりに，ダークモードでは暗い背景に対して同程度のコントラストになるよう明るさを自動で補正して表示する．色相はなるべく保つので，独自に設定した色もそのまま使える．検索語の強調色は逆に暗く補正する．
- **外字の表示**: 外字は黒の型として作り，描画時に周囲の文字色で塗るようにした．ダークモードでも外字が見え，外観の切り替えにも即座に追従する．
- **背景と独自描画部品**: 本文の背景，ナビゲーションバー，クイックタブ，一括検索の背景，外字一覧，環境設定の＋/−ボタン，単色アイコンをライト/ダーク両方の配色にした．ライトモードの見た目は従来どおり．
- **外観の自動切り替え**: 夜間に自動でダークモードに切り替わる設定でも，起動中にそのまま追従する．
- **印刷**: ダークモード中でも白地に黒字で印刷する．横書きは用紙の幅で折り返す．

### 5. EPWING 以外の辞書形式
辞書フォルダに置くと，起動時 (または再走査時) に取り込む．取り込んだ内容は `~/Library/Application Support/kotonoko/Index` に SQLite の索引として保存し，元のファイルが変わらない限り作り直さない．取り込み中は小さな進行状況パネルが出て，その間もほかの辞書は使える．

| 形式 | ファイル | 備考 |
|---|---|---|
| StarDict | `.ifo` (`.idx`/`.idx.gz`, `.dict`/`.dict.dz`, `.syn`) | sametypesequence, XDXF にも対応 |
| MDict | `.mdx` (版 1.2/2.0) | zlib/LZO 圧縮, 索引の暗号化 (Encrypted=2) に対応．`.mdd` (画像・音声) と版 3.0，登録キーの要る暗号化には非対応 |
| PDIC | `.dic` (PDIC/Unicode) | |
| 英辞郎テキスト | `.txt` (`■見出し : 訳`) | Shift_JIS/UTF-8/UTF-16 |
| PDIC 1行テキスト | `.txt` (`見出し /// 訳`) | |
| Yomitan (Yomichan) | `.zip` | 用語集と漢字の項目 |
| macOS の辞書 | ― | 「ツール」メニューの「macOS の辞書を使う」で，辞書アプリで有効にしている辞書を加える |

検索は前方一致，後方一致，全文検索ができる．大文字小文字，アクセント記号，カタカナとひらがなの違いは無視する．

### 6. 追加した機能 (「表示」「ツール」メニュー)
- **全文検索**: EPWING 辞書は「ツール」→「全文索引を作る…」で本文の索引を作ると，検索方法に「全文検索」が加わる (SQLite FTS5 の trigram)．索引は大きく，圧縮された辞書ファイルの 10 倍近くになることがある (14 MB の辞書で約 110 MB，作成に約 15 秒)．EPWING 以外の形式は取り込み時に索引ができる．
- **原形でも引く**: 見つからなかった語は活用形とみなし，原形でも引く (designed → design, went → go, 食べた → 食べる, 待っている → 待つ)．英語は NaturalLanguage の見出し語化と語尾の規則，日本語は活用語尾の規則による．
- **どこからでも引く (⌃⌥K)**: ほかのアプリで選んだ語を小さなパネルで引く．アクセシビリティの許可があれば選択中の文字列を，無ければクリップボードの文字列を引く (許可は求めない)．
- **単語帳**: ⌘D で表示中の項目を単語帳に加え，⇧⌘D で一覧を表示する．Anki 用のタブ区切りテキストまたは CSV に書き出せる．
- **拡大・縮小**: ⌘+ / ⌘− / ⌘0 で本文の文字の大きさを変える (ネット辞書の表示にも効く)．
- **読み上げ (⌥⌘S)**: 選んだ文字列，または見出し語を，言語を判定して読み上げる．
- **外字のコピー**: 本文をコピーすると，テキストでは外字を代替文字 (無ければ〓) に置き換える．リッチテキストには外字の画像が入る．
- **URL スキーム**: `kotonoko://search?q=語` でコトノコの窓で引き，`kotonoko://lookup?q=語` でパネルに出す．`&dictionary=辞書名` で辞書を選べる．
- **ショートカット (macOS 13 以降)**: 「コトノコで調べる」(本文をテキストで返す) と「コトノコで表示」の2つの操作を使える．
- **ネット辞書**: 終了した goo 辞書と Yahoo!辞書を外し，Weblio (国語・英和和英)，コトバンク，英辞郎 on the WEB，Wikipedia，Wiktionary を https で加えた．「ツール」→「ネット辞書を使う」で辞書の一覧に加わる．表示は WKWebView に移行した．

---
## バイナリーリリース

Github Release ページにて、macOS 用のビルド済みバイナリを配布しています。

## ビルドおよびインストール手順

### 必要環境
- macOS 12.0 以降 (Xcode 26 以降は配備ターゲット 11.0 をサポートしないため)
- Xcode または Command Line Tools

#### 準備: Command Line Tools のインストール
ターミナルで以下を実行します。
```bash
xcode-select --install
```

### ビルド手順

1. リポジトリのクローン:
   ```bash
   git clone https://github.com/YOUR_USERNAME/kotonoko.git
   cd kotonoko
   ```

2. 依存ライブラリ (eblib) のコンパイル:
   ```bash
   ./eblib/build.sh
   ```
   修正済みの EB ライブラリ 4.4.3 のソースは `eblib/eb-4.4.3` に入っている．`build.sh` は arm64 と x86_64 の Universal な静的ライブラリ `eblib/eb-4.4.3/eb/.libs/libeb.a` を作る．

3. コトノコ本体のビルド (Release ビルド):
   ```bash
   xcodebuild -project ebooks.xcodeproj -target kotonoko -configuration Release build
   ```
   ビルド完了後、`build/Release/kotonoko.app` が生成されます。

4. アプリケーションの配置:
   ```bash
   cp -R build/Release/kotonoko.app /Applications/
   ```

---

### 初回起動時の注意事項 (未署名アプリの起動)
開発者署名がないため、macOS の Gatekeeper により警告が表示される場合があります。

- **GUIで開く場合**: `kotonoko.app` を Control キーを押しながらクリックし、「開く」を選択してください。
- **ターミナルで属性解除する場合**:
  ```bash
  xattr -cr /Applications/kotonoko.app
  ```

---

## ライセンス

本ソフトウェアは `LICENCE.md` に定める BSD 3-Clause License に従います。

Copyright (c) 1998-2012 Atsushi Tagami. All rights reserved.
Redistribution and use in source and binary forms, with or without modification, are permitted provided that the conditions in `LICENCE.md` are met.
