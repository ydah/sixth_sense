# スコアリングの根拠

この文書は、SixthSense がテストファイルごとに算出する Adequacy、Redundancy、Quality の意味、計算方法、学術的根拠をまとめたものである。現行実装を正とし、論文が直接定義・検証した部分と、SixthSense が運用上導入した判断を区別して記載する。

## 根拠の読み方

各指標の根拠は、次の3種類に分ける。

- **論文由来**: 指標の概念または比率が論文で定義されている。
- **論文を踏まえた実装**: 論文の知見を Ruby のテストへ適用するため、近似やヒューリスティックを用いている。
- **SixthSense のポリシー**: 重み、閾値、減点幅、集約方法など、論文から一意には決まらない運用上の選択である。

したがって、0--100 のスコア全体が特定の論文で妥当性検証された尺度という意味ではない。スコアは、複数の研究知見を一貫したルールで CI の判断材料へ変換したものとして扱う。

## 全体の計算

解析はテストファイル単位で行い、利用できる測定値だけを使う。解析 Level による違いは次のとおりである。

| Level | Adequacy | Redundancy | Quality |
|---|---|---|---|
| 0 | 未測定 | コードクローン | テストスメル、アサーション密度、flaky 要因 |
| 1 | ブランチまたは行カバレッジ、checked coverage | ブランチ要件による最小化 | Level 0 と同じ |
| 2 | Level 1 + mutation score | kill matrix があれば mutation 要件、なければ Level 1 | Level 0 と同じ |

各軸を `A`、`R`、`Q` とすると、ファイルの合成スコアは次式である。

```text
composite = min(A, R, Q)  # 未測定の軸は除外
```

最弱の軸を隠さないためのガードレール向けポリシーであり、この集約式自体に直接対応する論文はない。実装は [`Scoring::Aggregator`](../lib/sixth_sense/scoring/aggregator.rb) にある。

## Adequacy

Adequacy は「テストが対象コードの誤りを検出するのにどの程度十分か」を表す。構造的に実行した範囲だけでなく、結果が検査されたか、人工的な欠陥を実際に識別できるかを組み合わせる。

### 軸スコア

利用可能な指標を次の基本重みで加重平均し、欠けた指標の重みは残りの指標へ比例配分する。

```text
A = (0.60 * MS + 0.25 * COV + 0.15 * CC) / 利用可能な重みの合計

MS  = mutation score
COV = branch coverage。取得できなければ line coverage
CC  = checked coverage
```

全指標がある Level 2 では `60:25:15`、Level 1 で `COV` と `CC` がある場合は再正規化により `62.5:37.5` となる。mutation score が測定されていれば軸の confidence は `high`、なければ `medium`、全指標が未測定なら Adequacy も未測定となる。

mutation score を最重視する序列は、ミュータント検出と実欠陥検出の関係を確認した Just et al. と、スイートサイズを統制すると相関が弱くなる一方、高い mutation score を目指すことには有用性があるとした Papadakis et al. に基づく。mutation を 100% の根拠とせず coverage と checked coverage を残すのは、この限界を反映するためである。ただし、`0.60 / 0.25 / 0.15` という絶対値は論文から導出された係数ではなく SixthSense のポリシーである。

主な根拠:

- [Just et al., "Are Mutants a Valid Substitute for Real Faults in Software Testing?" (FSE 2014)](https://doi.org/10.1145/2635868.2635929)
- [Papadakis et al., "Are Mutation Scores Correlated with Real Fault Detection?" (ICSE 2018)](https://doi.org/10.1145/3180155.3180183)
- [Inozemtseva and Holmes, "Coverage Is Not Strongly Correlated with Test Suite Effectiveness" (ICSE 2014)](https://doi.org/10.1145/2568225.2568271)
- [Schuler and Zeller, "Assessing Oracle Quality with Checked Coverage" (ICST 2011)](https://doi.org/10.1109/ICST.2011.32)

### Coverage

ブランチ情報が1件以上あればブランチカバレッジを優先し、なければ行カバレッジを使う。

```text
coverage ratio = 実行された要件数 / 全要件数
COV             = 100 * coverage ratio
```

要件は `(source path, branch or line)` の組で数える。ブランチカバレッジを使った結果の confidence は `medium`、行カバレッジへのフォールバックは `low` である。80% 未満で `low_coverage` finding を出すが、80% は警告用のポリシーであり、十分性を保証する学術的境界値ではない。

Zhu, Hall, and May はテスト十分性基準を体系化し、文・分岐などの構造カバレッジを「満たしたテスト要件の割合」として扱う基盤を与えている。一方、Inozemtseva and Holmes は、スイートサイズを統制すると coverage と fault detection effectiveness の相関が低度から中程度であり、coverage を品質目標として過信すべきでないと報告した。このため SixthSense では coverage を Adequacy の一要素に留める。

設定で `adequacy.coverage_transform: calibrated` を選ぶと、次の変換を行う。

```text
COV = 100 * (1 - (1 - coverage_ratio) ** gamma)
```

既定の `gamma` は `0.5` である。これは Inozemtseva and Holmes の注意点を運用へ反映するための較正関数であり、論文が提案した式ではない。既定の `raw` では変換せず、生の比率を使う。

主な根拠:

- [Zhu, Hall, and May, "Software Unit Test Coverage and Adequacy" (ACM Computing Surveys 1997)](https://doi.org/10.1145/267580.267590)
- [Inozemtseva and Holmes, "Coverage Is Not Strongly Correlated with Test Suite Effectiveness" (ICSE 2014)](https://doi.org/10.1145/2568225.2568271)

### Mutation score

mutation score は、除外対象ではないミュータントのうちテストが kill した割合である。

```text
MS = 100 * killed / (generated - excluded)

excluded = skipped + equivalent と明示された mutant
```

`# sixth_sense:equivalent <mutant-id>` で明示された equivalent mutant と、演算子設定などにより skipped になった mutant は分母から除く。equivalent 判定は一般に自動化が難しいため、自動推測は行わない。既定の `timeout_policy: killed` ではタイムアウトも振る舞いの差として kill に数え、`separate` では分母には残すが kill には数えない。

Jia and Harman は mutation testing の発展、mutation score、equivalent mutant などの主要な妥当性上の脅威を整理している。Just et al. は、coverage の交絡を考慮しても mutant detection と real fault detection に統計的な関係があることを示した。Papadakis et al. は、スイートサイズ統制後の予測相関が弱いことも示している。このため SixthSense の mutation score は欠陥数の推定値ではなく、「現在の mutation operator が作った振る舞いの差をテストが識別した比率」である。

サンプリング、20% を超える timeout、設定値を超える equivalent 比率は finding として明示する。これらの閾値は測定上の注意を促すポリシーであり、論文由来の普遍的な境界値ではない。

主な根拠:

- [Jia and Harman, "An Analysis and Survey of the Development of Mutation Testing" (IEEE TSE 2011)](https://doi.org/10.1109/TSE.2010.62)
- [Just et al., "Are Mutants a Valid Substitute for Real Faults in Software Testing?" (FSE 2014)](https://doi.org/10.1145/2635868.2635929)
- [Papadakis et al., "Are Mutation Scores Correlated with Real Fault Detection?" (ICSE 2018)](https://doi.org/10.1145/3180155.3180183)

### Checked coverage

checked coverage は、実行行のうち assertion の oracle に関連付けられた行の割合である。

```text
CC = 100 * |checked lines ∩ executed lines| / |executed lines|
```

Schuler and Zeller の定義は、oracle に影響する covered statement の dynamic slice を求める。SixthSense は Ruby VM レベルの dynamic backward slicing を実装しておらず、`TracePoint` で assertion 呼び出し中または直前に観測した SUT 行を checked とする近似である。

- `windowed` は assertion 直前の既定20行も checked とする。通常の `expect(subject)` や `assert_equal expected, actual` では subject が assertion メソッドへ入る前に評価されるため、その実行を捉えるためである。
- `strict` は直前行を含めず、assertion 呼び出し境界の内側で観測した行だけを checked とする。

この近似には false positive と false negative の両方があり、原論文の checked coverage の完全再現ではない。そのため Adequacy への基本重みは `0.15`、analyzer confidence は `medium` としている。この重みも実装ポリシーである。

主な根拠:

- [Schuler and Zeller, "Assessing Oracle Quality with Checked Coverage" (ICST 2011)](https://doi.org/10.1109/ICST.2011.32)
- [Schuler and Zeller, "Checked Coverage: An Indicator for Oracle Quality" (STVR 2013)](https://doi.org/10.1002/stvr.1497)

## Redundancy

Redundancy は「同じテスト要件を維持したまま代表集合から外れるテストがどの程度少ないか」を表す。高いほど冗長候補が少ない。テストを安全に削除できる確率ではない。

### 採用する指標の優先順位

複数の結果を平均せず、次の順で最初に測定できたものを軸スコアに採用する。

```text
mutation-based > coverage-based > clone-based
```

kill set は単なる実行経路よりもテストが識別した振る舞いの差を表すため、完全な kill matrix があれば mutation-based を使う。`mutation.mode: score` はテストケース別の kill set を持たないため、mutation score があっても Redundancy には使えない。優先順位は研究知見を踏まえた SixthSense のポリシーであり、三指標の統計的な最適合成を示すものではない。

### Requirement-based redundancy

coverage-based と mutation-based は同じ最小化アルゴリズムを使い、テストごとの要件集合 `R(t)` だけが異なる。

```text
coverage-based: R(t) = テスト t が通過した branch の集合
mutation-based: R(t) = テスト t が kill した mutant id の集合
```

全要件を被覆する代表テスト集合 `S` を貪欲法で選ぶ。各反復では未被覆要件を最も多く覆うテストを選び、同数なら assertion 数が多いテスト、さらに同数ならファイル内で先に定義されたテストを選ぶ。

代表集合に入らなかったテストを冗長候補 `C` とし、次式でスコア化する。

```text
R = 100 * (1 - sum(penalty(t) for t in C) / |T|)

penalty(t) = 1.0  assertion signature 集合が代表テストのいずれかと同じ
             0.5  要件は重なるが assertion signature 集合が異なる
```

assertion signature は matcher と正規化した subject expression の組である。異なる oracle を持つテストの減点を半分にするのは、coverage を維持する最小化でも fault detection capability を損なう場合があるという Rothermel et al. の結果を保守的に反映したヒューリスティックである。`1.0 / 0.5` の値は論文から推定した係数ではない。

Harrold, Gupta, and Soffa は、テストと要件の対応から必要な要件を維持する代表集合を選ぶ test suite reduction を提示した。Rothermel et al. は最小化によって fault detection capability が大きく損なわれる場合を実証した。Koochakzadeh and Garousi は coverage 情報だけによる冗長判定の false positive を指摘し、人間の確認と mutation analysis を用いて fault detection ability を維持する方法を提案した。したがって SixthSense の finding は自動削除命令ではなくレビュー候補である。

coverage-based の confidence は `medium`、mutation-based は `high` である。これは入力データの識別力を表す区分であり、個々の候補が真に削除可能であることを保証しない。

主な根拠:

- [Harrold, Gupta, and Soffa, "A Methodology for Controlling the Size of a Test Suite" (ACM TOSEM 1993)](https://doi.org/10.1145/152388.152391)
- [Rothermel et al., "An Empirical Study of the Effects of Minimization on the Fault Detection Capabilities of Test Suites" (ICSM 1998)](https://doi.org/10.1109/ICSM.1998.738487)
- [Koochakzadeh and Garousi, "A Tester-Assisted Methodology for Test Redundancy Detection" (Advances in Software Engineering 2010)](https://doi.org/10.1155/2010/932686)
- [Yoo and Harman, "Regression Testing Minimization, Selection and Prioritization: A Survey" (STVR 2012)](https://doi.org/10.1002/stvr.430)

### Clone-based redundancy

Level 0 では、コメント、文字列、シンボル、数値、空白を正規化したテスト本体が同一のものをグループ化する。各グループの先頭以外を duplicate として数える。

```text
R_clone = 100 * (1 - duplicate_count / |T|)
```

Roy and Cordy の clone taxonomy における Type-1 と、リテラル差の一部を吸収した Type-2 相当の低コストな近似である。識別子の一般的な rename や Type-3/4 clone は扱わない。構文的な重複だけでは意味的な冗長性を判定できないため、confidence は `low` とする。

主な根拠:

- [Roy and Cordy, "A Survey on Software Clone Detection Research" (Queen's University Technical Report 2007)](https://plg.uwaterloo.ca/~migod/846/papers/roy-CloningSurveyTechReport.pdf)

## Quality

Quality は「テストコードに保守性・診断性・決定性を損なう兆候がどの程度少ないか」を表す。プロダクションコードの品質やテストの fault detection effectiveness を直接測る軸ではない。

### 軸スコア

次の3つを個別に算出し、最小値を Quality とする。

```text
Q = min(test smell score, assertion density score, flakiness score)
```

一つの強い弱点を他の良好な値で相殺しないための SixthSense のポリシーであり、この最小値集約に直接対応する論文はない。各 analyzer の confidence が `high` なのは、同じソースから決定的に再計算できることを表す。Ruby 向け検出規則の precision/recall や、スコアと将来欠陥との外的妥当性が `high` であるという意味ではない。

### Test smell score

検出する smell と重みは次のとおりである。

| Weight | Smell |
|---:|---|
| 3 | `assertion_roulette`, `eager_test`, `mystery_guest`, `sleepy_test` |
| 2 | `general_fixture`, `conditional_logic`, `sensitive_equality`, `empty_or_pending` |
| 1 | `duplicate_assert`, `magic_number` |

同じ smell が大きなファイルを単独で支配しないよう、種類ごとの件数を既定5件で打ち切り、実行可能なテスト行数で正規化する。

```text
penalty  = sum(weight(r) * min(count(r), smell_cap))
loc_norm = max(executable_test_loc / 100, 1)
Q_smell  = clamp(100 - 12 * penalty / loc_norm, 0, 100)
```

van Deursen et al. と Meszaros は test smell の概念とカタログを整理した。Peruma et al. の tsDetect は Java の19 smell に対する静的検出規則を実装・評価した。Bavota et al. は test smell が comprehension と maintenance に悪影響を持つ証拠を示し、Spadini et al. は smell のあるテストの change-proneness、defect-proneness、および対象 production code の defect-pronenessとの関連を調べた。

SixthSense の規則はこれらを Ruby/RSpec/Minitest/test-unit の構文へ移植したもので、tsDetect の Java AST detector の完全移植ではない。weight の3段階、`smell_cap = 5`、係数 `12`、個々の正規表現や閾値は、研究で学習・検証された係数ではなく、影響の序列を保ったヒューリスティックである。

主な根拠:

- [van Deursen et al., "Refactoring Test Code" (XP 2001)](https://ir.cwi.nl/pub/4324)
- [Meszaros, "xUnit Test Patterns: Refactoring Test Code" (2007)](https://xunitpatterns.com/)
- [Peruma et al., "tsDetect: An Open Source Test Smells Detection Tool" (ESEC/FSE 2020)](https://doi.org/10.1145/3368089.3417921)
- [Bavota et al., "Are Test Smells Really Harmful? An Empirical Study" (EMSE 2015)](https://doi.org/10.1007/s10664-014-9313-0)
- [Spadini et al., "On the Relation of Test Smells to Software Code Quality" (ICSME 2018)](https://doi.org/10.1109/ICSME.2018.00010)

### Assertion density score

テストファイル内の assertion 数を実行可能行数で割る。

```text
density = assertions / executable_test_loc

density >= density_min のとき:
  Q_density = 100

density < density_min のとき:
  Q_density = 100 - 10 * (1 - density / density_min)
```

`density_min` の既定値は `0.05` で、低密度時の減点は最大10点である。過剰な assertion には加点せず、Assertion Roulette で別に扱う。

Kudrjavets, Nagappan, and Ball が調査したのは主にプロダクションコード中の software assertion と fault density の関係であり、テスト assertion 密度の閾値や得点式を直接検証した研究ではない。したがって、この analyzer は「観測点が極端に少ないテストを補助的に検出する」ための外挿である。`0.05` と最大10点という値は SixthSense のポリシーである。

主な根拠:

- [Kudrjavets, Nagappan, and Ball, "Assessing the Relationship between Software Assertions and Code Quality: An Empirical Investigation" (ISSRE 2006)](https://doi.org/10.1109/ISSRE.2006.14)

### Flakiness score

各テストケースについて、次の静的トリガーを一つ検出する。

- `sleep`
- `Time.now`、`Date.today`、`DateTime.now` による wall-clock time
- RSpec/Minitest の order 設定または `rand` による順序・乱数依存

```text
Q_flaky = max(100 - 20 * trigger_test_count, 0)
```

Luo et al. は flaky test の修正事例を調査し、async wait、時刻、順序、乱数などの root cause を分類した。SixthSense はその分類に対応する構文を静的に警告するが、テストを繰り返し実行して非決定性を観測する detector ではない。トリガーがあっても flaky とは限らず、トリガーがなくても concurrency、network、resource leak などによって flaky になり得る。1件20点の減点は実装ポリシーである。

主な根拠:

- [Luo et al., "An Empirical Analysis of Flaky Tests" (FSE 2014)](https://doi.org/10.1145/2635868.2635920)

## 解釈上の注意

- 軸スコアはテストファイル間の比較と継続的な悪化検知に使う。異なる言語・組織・テスト粒度をまたいだ絶対品質の比較には使わない。
- finding は調査の開始点であり、自動的なテスト削除や品質保証の結論ではない。
- coverage 100 は oracle の妥当性を保証せず、mutation score 100 も実欠陥をすべて検出することを保証しない。
- checked coverage は原論文の dynamic slicing ではなく TracePoint 近似である。
- clone と test smell は Ruby 向けヒューリスティックであり、参照研究の detector と同じ precision/recall を主張しない。
- confidence は主として利用した測定方式の強さと再現性を表し、学術的妥当性の確率ではない。

実行時に analyzer 単位の参照文献を確認するには、次のコマンドを使える。

```sh
ruby -Ilib exe/sixth_sense explain adequacy/mutation
ruby -Ilib exe/sixth_sense explain redundancy/mutation_based
ruby -Ilib exe/sixth_sense explain quality/test_smells
```
