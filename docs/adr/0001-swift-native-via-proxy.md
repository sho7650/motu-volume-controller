# ADR-0001: MOTUWebSocketProxy に Swift から直接つないで Main Out を操作する

- 状態：Accepted（2026-12-15 利用者承認。起案 2026-12-15）
- 関連：[設計書 §2・§3](../design/phase3-design.md)

## 背景

操作したいのは本体の MAIN VOL ノブと同じ値（kMainTrim 5011 index 0）。Phase 1・2 で、この値を MOTUWebSocketProxy 経由で読み書きでき、本体の表示・CueMix・ノブと一致することを確かめた。

## 決定

Swift のネイティブアプリが `ws://127.0.0.1:1281/<シリアル>` に直接つなぎ、Device Password で認証して kMainTrim と kMuteEnable を読み書きする。

## 採らなかった案

| 案 | 採らなかった理由 |
|---|---|
| Core Audio の出力の音量 | 本体のノブと別の値で、ノブを回しても変わらない（Phase 1 で確認） |
| CueMix 5 を自動操作する（CDP、画面の座標） | CueMix の起動が前提になる。ノブと同じ値ではない（koBusFader）。画面の自動操作は範囲外 |
| 非公式の Web API ライブラリを使う | ライセンスがなく流用できない。Node などの実行環境が要る |

## 結果

- 良い点：CueMix を起動していなくても動く。ノブとの同期が受信だけで済む。
- 悪い点：MOTU の非公開のプロトコルに依存する。ファームウェアの更新で変わりうるので、接続のたびに APIVersion と型番を確かめ、違えば読むだけにする。
