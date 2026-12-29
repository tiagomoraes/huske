# Huske em Liquid Glass: proposta

Status: **proposta**, nada implementado. Escrita em 21/12/2026.

Base: branch `feat/improve-ui-ux` (“Água parada”), commit `5d296df`. Os caminhos citados abaixo são desse branch: `macos/Sources/Huske/…` (Mac), `ios/Huske/…` e `ios/Shared/…` (iPhone).

Os mocks visuais ficam em quatro páginas HTML fora do repositório, na pasta da conversa: `lg-principios-5e1a.html`, `lg-mac-3b7e.html`, `lg-iphone-9d41.html` e `lg-movimento-a83c.html`. As páginas “antes” usam renders reais do branch. Por isso não entram no repo: renders podem mostrar o nome da máquina e caminhos locais.

Régua principal: [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass). A seção 10 confere cada recomendação dela contra o Huske.

---

## 1. Tese

O Huske é um instrumento quieto. O que importa é a fala, e o texto transcrito é o conteúdo.

No macOS e no iOS 26 e 27, o Liquid Glass entra como a camada das mãos: barra de ferramentas, transporte de gravação, busca, popover da barra de menus, folhas. Ele nunca entra na camada da leitura.

O trabalho maior não é desenhar vidro, e sim deixar o sistema desenhar. Saem:

- o cromo de janela pintado à mão;
- as barras escondidas;
- os degradês que imitam borda de rolagem;
- a família de botões própria.

Com isso, o vidro, a borda de rolagem e os ajustes de transparência e contraste do 26 e do 27 chegam sem código. A cor continua significando alguma coisa: vermelho só para gravação, tijolo só onde o sistema usaria azul.

Esta tese não é um “skin”. A maior parte das mudanças troca peças feitas à mão por componentes do sistema (lista, split view, barra de navegação, formulário, folha). Isso muda a estrutura das telas, não só a pintura.

## 2. Princípios

### 2.1 Duas camadas

| Camada | O que entra | Material |
|---|---|---|
| Controles e navegação | barra de ferramentas, transporte de gravação, busca, popover da barra de menus, folhas, paleta de comandos, deck e mini transporte do iPhone, player do iPhone | vidro do sistema; vidro próprio só numa lista fechada (2.3) |
| Conteúdo | lista de gravações, documento em serifa, palco de gravação, inspetor, formulários | opaco: `Theme.canvas`/`Brand.canvas` ou o fundo do sistema |
| Janela | fundo e barra de título | do sistema, sem cor própria |

### 2.2 Vidro: faça e não faça

| Faça | Não faça | Hoje no Huske |
|---|---|---|
| Vidro só em navegação e controles ([Materials](https://developer.apple.com/design/human-interface-guidelines/materials): “best reserved for the navigation layer”) | Vidro em cartões de conteúdo, linhas de lista, falas | conforme (DESIGN.md já proíbe) |
| Dentro de vidro, preenchimentos e estilos do sistema | Vidro sobre vidro (botões de vidro dentro do popover ou de uma folha) | popover usa `SecondaryButtonStyle` (branco elevado com sombra) dentro do vidro |
| Tinta só na ação principal: Record (`.glassProminent`, vermelho de sinal) | Tingir grupos inteiros ou o deck | deck do iPhone tingido com `Brand.well` |
| Borda de rolagem do sistema (`scrollEdgeEffectStyle`, `safeAreaBar`) | Esconder a barra e pintar degradê por cima | `HiddenToolbarBackground`, `SeamlessWindowChrome`, degradês em `ios/Huske/UI/RootView.swift` e `RecorderPanel.swift` |
| Cantos concêntricos (`ConcentricRectangle`, `.rect(corner: .containerConcentric)`) | Raios fixos aninhados | raios fixos (4/6/8/14 no Mac, deck 38 no iPhone, paleta 18, poço do popover calculado à mão) |
| Num grupo de vidro, só ícones ou só texto | Segmentado de texto e ícones no mesmo grupo | barra de Transcripts: `Original/Cleaned` + Copy + More num `ToolbarItemGroup` |
| Estado em palavras curtas, anel e relógio | Pílula mono em caixa alta (“REC”) | selo “REC” no Dock (`RootView.swift`, `NSApp.dockTile.badgeLabel`) |

### 2.3 Lista fechada de vidro próprio

Fora das barras, folhas, popovers e menus do sistema, só estes elementos desenham vidro com `glassEffect`. Todos passam por `GlassEffectContainer`.

1. **Mac:** o cluster Record → transporte da barra de ferramentas.
2. **Mac:** a paleta de comandos (⌘K).
3. **iPhone:** o deck de gravação e o mini transporte.
4. **iPhone:** a barra do player na transcrição.
5. **iPhone:** os botões redondos de busca e Mac na barra de baixo. Usam `.buttonStyle(.glass)`, não vidro desenhado.

Qualquer outro vidro próprio precisa de motivo escrito no PR.

### 2.4 O que fica do “Água parada”

- `StateRing` e frases curtas em caixa de frase.
- New York (serifa) para a fala. Mono só para tempo.
- Botões em Title Case, em estilos e tamanhos do sistema.
- `Form` agrupado nativo.
- Tijolo `#B4472F` / `#D4644D` só onde o sistema usaria azul. Vermelho de sinal `#E0452B` / `#FF5B40` só para gravação.
- A marca: uma barra e três linhas de 27 · 19 · 11 com pontas redondas.

Desvio consciente: o Adopting pede cabeçalhos de seção em title-style. O Huske mantém caixa de frase (ver 10 e 12).

## 3. O que mudou do 26 para o 27

O 27 acalma o Liquid Glass e favorece quem usa componentes do sistema.

| Tema | 26 | 27 | Impacto no Huske | Verificação |
|---|---|---|---|---|
| Barra lateral (Mac) | placa de vidro flutuante | de ponta a ponta. Os ícones usam a cor de destaque do app por padrão ([HIG Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), jun 2026) | `List(selection:)` e seleção do sistema. Decidir sobre os ícones (12) | HIG + [mjtsai](https://mjtsai.com/blog/2026/06/09/golden-gate-sidebars-and-toolbars/) |
| Barras de ferramentas | grupos flutuantes, borda suave | barra contínua sob os controles quando há conteúdo por baixo; `visibilityPriority` (macOS 26.1+, iOS 27); `ToolbarOverflowMenu` e `.topBarPinnedTrailing` (iOS 27) | parar de esconder o fundo da barra para herdar o comportamento | [WWDC26 269](https://developer.apple.com/videos/play/wwdc2026/269/) + docs de API |
| Transparência | 26.1: Clara ou Tingida | controle deslizante do claro ao tingido, padrão no meio | nunca depender de vidro claro | [MacRumors](https://www.macrumors.com/2026/06/10/how-liquid-glass-is-changing-in-ios-27), [9to5Mac](https://9to5mac.com/2026/09/22/macos-27-gives-you-more-control-over-liquid-glass/). Nome exato do ajuste **não verificado** |
| Aparência | borda clara | borda mais escura, especular mais brilhante | o fallback de material não imita o especular | [MacStories](https://www.macstories.net/stories/macos-27-the-macstories-review/2/) |
| Menus | ícones em muitos itens | ícones “sparingly and with purpose”; todos ou nenhum por grupo; menus da barra de menus com poucos ícones | menus do Huske sem ícones, salvo ações padrão | HIG Menus (jun 2026) + sessão 269 |
| Janelas inativas | — | Mac e iPad escurecem; `\.appearsActive` | apagar realces desenhados à mão quando inativa | sessão 269 |
| Vidro interativo no Mac | `.interactive()` existe | passa a reagir também no Mac | transporte com `.interactive()` | **parcial**: API desde 26; efeito no Mac citado na 269 |
| Abas (iOS) | `Tab(role: .search)` | `Tab(role: .prominent)` | não se aplica (iPhone sem abas) | sessão 269 |
| Raios de janela | mais redondos | ajustes no 27 | só afeta quem usa raio concêntrico | **não verificado** em detalhe |

## 4. Mudanças por tela: Mac

### 4.1 Janela e barra lateral

**Arquivos:** `RootView.swift`, `HuskeApp.swift`.

**Hoje:**

- `NavigationSplitView` com uma `List` sem binding de seleção.
- A seleção é desenhada à mão (`SidebarSelectionPill` em `listRowBackground`), e só o ícone selecionado fica em tijolo.
- `SidebarFooter` leva Settings e o `UpdateChip` no pé da barra.
- `SeamlessWindowChrome` deixa a barra de título transparente, tira o separador e pinta a janela com `Theme.canvasNSColor`.
- `HiddenToolbarBackground` esconde o fundo da barra.

**Proposta:**

- `List(selection: $model.pane)` com `Label` por painel. Sai `SidebarSelectionPill`, e a seleção, o tamanho de linha, o teclado e o VoiceOver passam a ser do sistema.
- Seleção só por contraste, como no Linear (preferência do usuário, 2026-12-21). Peso, largura e variante do ícone nunca mudam, e nada na sidebar usa tijolo. Em repouso, texto e ícone ficam em `Theme.ink2`. Em hover e no selecionado, os dois vão para `Theme.ink`. A pílula diferencia os estados: `Theme.selection` × 0,6 no hover e `Theme.sidebarSelection` no selecionado. A pílula continua desenhada à mão, sem `List(selection:)`, que pinta a linha de tijolo quando a lista tem foco. O aviso de update segue a mesma regra. A única cor da sidebar é o ponto vermelho de gravação. É um desvio consciente da HIG, que por padrão pinta os ícones da sidebar com o acento. Os valores medidos do Linear estão em `lg-selecao-contraste-3d7a.html`.
- Settings sai do pé da barra. Fica em ⌘, e no menu do app; a HIG pede para evitar ações críticas no pé da barra lateral. O aviso de update fica, discreto.
- Removidos: `SeamlessWindowChrome` e `HiddenToolbarBackground`. A separação entre barra e conteúdo passa a ser a borda de rolagem do sistema.
- O canvas continua como fundo do **conteúdo** (palco e documento). Não pinta mais a janela.
- Títulos: `navigationTitle` + `navigationSubtitle` (macOS 13+) por painel, no lugar do `PageTitle` de 24 pt dentro do conteúdo.
- Comandos de menu para tudo que estiver na barra (HIG Toolbars):
  - “Pause Recording” / “Resume Recording”, que hoje só existe no transporte;
  - “Show Original” no menu View;
  - “Copy Transcript” no Edit. Ver também `onCopyCommand` em 4.5.

### 4.2 Record e transporte

**Arquivos:** `RecordControl.swift`, `RootView.swift` (`RecordToolbar`), `Glass.swift`.

**Hoje:**

- `ToolbarItem(placement: .navigation) { RecordControl() }` + `ToolbarSpacer(.flexible)`, com ramificação no nível da View.
- Parado: `Label("Record", systemImage: "record.circle")` com `.glassProminent` tingido de sinal no 26 e `.borderedProminent` antes.
- Gravando: `LiveMark` (a marca como medidor, 20 Hz), `SessionClock`, Pause e o Stop em dois cliques (3 s para desarmar).
- O vidro é da barra. O morph é `.motion(Theme.morph)`.

**Proposta:**

- **Posição:** `.primaryAction`, na ponta direita. Essa borda tem a mesma coordenada em todos os painéis e larguras, e é onde a HIG põe a ação principal. É uma pergunta (1): hoje está à esquerda, no modelo da Música.
- **Uma peça só:** no 26+, `sharedBackgroundVisibility(.hidden)` no item. Record e transporte desenham o próprio vidro dentro de um `GlassEffectContainer`, com o mesmo `glassEffectID`.
  - Record: `Glass.regular.tint(Theme.signal).interactive()`.
  - Transporte: `Glass.regular.interactive()`.
  - A troca de estado roda em `withAnimation(Theme.morph)`.
  - O Stop armado cresce dentro do mesmo vidro: o rótulo “Stop” aparece em vermelho de sinal.
  - Isto pede um spike; ver a fase 0.
- **Antes do 26:** a mesma cápsula com `.regularMaterial` (`toolbarCapsuleBeforeGlass()` já faz isso).
- **Microfone e inspetor:** sobem para a barra, num grupo de vidro só com ícones e à esquerda do transporte. Saem de dentro do conteúdo (`RecordView.swift`: `MicrophoneMenu` e o `IconButton` ⓘ ao lado do `PageTitle`).
- **No máximo três grupos na barra:** [mic · inspetor] [transporte] no Now; [Copiar · Mais] [busca] [Record] em Transcripts.
- Mantém: rótulos de acessibilidade (“Confirm stop recording”, “Stop recording, needs confirmation”) e os anúncios do VoiceOver.

### 4.3 Now: o palco de gravação

**Arquivos:** `RecordView.swift`, `Components.swift`.

**Hoje:**

- Parado: `PageTitle("Now", "Nothing is recording")`, `QuietMark`, “Ready when you are”, `KeyHint` e o link de recuperação.
- Gravando: `PageTitle` com menu de microfone e ⓘ dentro do conteúdo, relógio de 68 pt, `BreathingDot` + frase de estado, `LiveTrace` e as falas em serifa (`SaidColumn`).

**Proposta:**

- O palco é só conteúdo: título da reunião, relógio, frase de estado com o nome do microfone, traço e falas. Nenhum vidro e nenhum cartão. Em repouso nada fica sob o vidro, como pede a Apple.
- O título vai para a barra (`navigationTitle` / `navigationSubtitle`).
- Relógio com `.contentTransition(.numericText())`. Os dígitos tabulares já existem.

### 4.4 Inspetor

**Arquivo:** `RecordView.swift` (`SessionDetails`).

**Hoje:** `.inspector` com `.background(Theme.canvas, ignoresSafeAreaEdges: .all)` e `HiddenToolbarBackground`.

**Proposta:**

- Tirar os dois. O inspetor do sistema já tem o fundo e o comportamento certos no 26 e no 27.
- Seções com o espaçamento do sistema.
- Botões em tamanho padrão: retângulo arredondado no regular; cápsula só no `.large` / `.extraLarge`, como o macOS desenha.

### 4.5 Transcripts

**Arquivos:** `TranscriptsView.swift`, `TranscriptCleanupCard.swift`.

**Hoje:**

- `HStack` feito à mão: coluna de lista de 316 pt, linha fina e `TranscriptDocumentPane`.
- A lista é um `LazyVStack` de botões com `rowWash`.
- `PageTitle("Transcripts")` com menu ⋯ dentro do conteúdo.
- `.searchable(placement: .toolbar)`.
- Na barra, um `ToolbarItemGroup` com o segmentado Original/Cleaned, Copy Text e More.

**Proposta:**

- **Lista nativa:** `List(selection:)` com `Section` por dia e seleção do sistema. Vêm de graça teclado, seleção múltipla e menus de contexto.
- **Layout:** duas opções, decididas no spike da fase 0.
  - A: `NavigationSplitView` de três colunas, como Mail, Notes e Voice Memos.
  - B: a lista nativa num `HSplitView` dentro do detalhe, se as três colunas brigarem com os painéis Now e iPhone.
- **Barra:** [Copiar · Mais] [busca] [Record], separados por `ToolbarSpacer(.fixed)`. Só ícones, cada um com rótulo de acessibilidade.
- **Original/Cleaned:** sai da barra. Vira o link “Show Original” na frase de procedência (“Cleaned up with … The original is kept.”), além do comando no menu View.
- **Copiar:** `.onCopyCommand` no documento. Assim ⌘C e Edit › Copy funcionam e ganham o ícone padrão.
- **Bordas de rolagem:** `.hard` na lista, onde os cabeçalhos de dia ficam fixos (é o uso que a Apple indica no Mac). `.soft` no documento. Uma por vista.
- **Título:** `navigationTitle("Transcripts")` + `navigationSubtitle` com a contagem.

### 4.6 Painel iPhone

**Arquivo:** `PhoneView.swift`.

**Hoje:** `PageTitle("iPhone")` dentro do conteúdo, linhas entre linhas finas numa coluna de 720 pt, e `PairPhoneSheet` (430 pt, QR de 216).

**Proposta:**

- Título na barra.
- Conteúdo em `Form(.grouped)` ou `List` com seções. Os botões de estilo próprio (6 usos) passam para estilos do sistema.
- A folha de pareamento fica sem fundo forçado.

### 4.7 Settings

**Arquivos:** `AppSettingsView.swift`, `SettingsForm.swift`, `ConfigView.swift`, `CalendarSettingsSection.swift`, `DictionaryCard.swift`, `CallNamesCard.swift`.

**Hoje:** `TabView` de 6 abas em 680×620; `Form{}.formStyle(.grouped).buttonBorderShape(.capsule).scrollContentBackground(.hidden).background(Theme.canvas)`.

**Proposta:**

- Manter o `TabView` com abas na barra (é o padrão de Settings do Mac) e o `Form(.grouped)`.
- Tirar `scrollContentBackground(.hidden)`, o fundo canvas e o `buttonBorderShape(.capsule)` global, para os controles terem forma e tamanho do sistema.
- `TrailingSwitchStyle` só reposiciona um `Toggle(.switch)` do sistema. Pode ficar.
- Permitir redimensionar na altura (Adopting: “support arbitrary window sizes”).

### 4.8 Popover da barra de menus

**Arquivos:** `MenuBarContent.swift`, `MenuBarGlyph.swift`, `HuskeApp.swift`.

**Hoje:** `MenuBarExtra(.window)` de 304 pt.

- Gravando: título, relógio de 36 pt, trecho em serifa num preenchimento de 4,5%, Pause (`SecondaryButtonStyle`, branco elevado com sombra), Stop (`SubtleSignalButtonStyle`), interruptores de Screenshots e Cleanup, a próxima reunião com Join e o rodapé.
- Parado: “Huske” + marca, `PopoverRecordControl` (poço em cápsula com `RecordShutter`, raio interno calculado à mão), agenda e rodapé.

**Proposta:**

- A janela do popover é a superfície de vidro. **A verificar em hardware no 26/27:** o fundo exato que o `MenuBarExtra(.window)` desenha.
- Dentro, nada de vidro e nada de sombra. Pause e Stop viram cápsulas de preenchimento (`Theme.selection` / `fill`). O Stop leva uma tinta leve de sinal.
- Raios internos concêntricos (`ConcentricRectangle`).
- O menu de contexto fica sem ícones (27).
- O ícone da barra de menus **fica como está**: imagem modelo monocromática com quatro estados e largura fixa de 14 pt. Não vira medidor animado, porque isso gasta CPU o tempo todo e o macOS já acende o indicador de microfone.

### 4.9 Paleta de comandos

**Arquivo:** `CommandPalette.swift`.

**Hoje:** sobreposição da janela inteira com véu `Color.black.opacity(0.12)` e painel de 580 pt (`RoundedRectangle(18)`) com `glassSurface`.

**Proposta:**

- Continua vidro próprio: é o caso legítimo, um controle transitório sobre o conteúdo.
- Raio concêntrico com a janela (`.rect(corner: .containerConcentric)` ou `ConcentricRectangle`), linhas sem vidro, atalhos em texto simples.
- Com Reduzir transparência, o painel fica fosco sem código: é o vidro do sistema.

### 4.10 Onboarding

**Arquivo:** `OnboardingView.swift`.

**Hoje:** `LogoMark` 64, `EngineSwitchRow`, `InstallConsole` e 7 usos de Primary/Secondary próprios.

**Proposta:**

- `.borderedProminent` e `.bordered` em `controlSize(.large)`. No 26 o large vira cápsula, sem código.
- O console de instalação continua conteúdo, num poço opaco.
- A marca fica, porque é a única tela onde ela faz sentido dentro da janela.

### 4.11 Folhas

**Arquivos:** `ModelPickerSheet.swift` (620), `RecoverSheet.swift` (540), `AccessibilityGuideSheet.swift` (460), `PhoneView.swift` (`PairPhoneSheet`).

**Hoje:** `.background(Theme.canvas)` e botões próprios.

**Proposta:**

- Tirar o fundo; a folha do sistema já tem o material certo (Adopting: “Audit the backgrounds of sheets and popovers”).
- Botões do sistema: `.keyboardShortcut(.defaultAction)` no principal e `.cancelAction` no cancelar.
- Conferir o conteúdo perto dos cantos mais redondos.

### 4.12 Notificações

**Arquivo:** `MeetingNotifier.swift`.

O sistema desenha as notificações. Muda só o texto: os botões de ação ficam em Title Case, como os outros botões (“Join and Record”, “Record Only”, “Join Only”). Hoje estão em caixa de frase.

### 4.13 Dock

**Arquivo:** `RootView.swift`.

**Hoje:** `NSApp.dockTile.badgeLabel = "REC"`.

**Proposta:**

- A: nenhum selo. Barra de menus, indicador de microfone e janela já dizem que está gravando.
- B: um ponto de sinal desenhado em `dockTile.contentView`, sem texto.

Pergunta 5.

### 4.14 Componentes compartilhados

**Arquivos:** `Theme.swift`, `Components.swift`.

**Hoje:**

- `CapsuleButtonBody` (Primary, Secondary, Record/Stop, SubtleSignal), com 31 usos fora do `Theme`. O tipo `.record` tem brilho em degradê e sombra vermelha, contra o próprio DESIGN.md; não achei uso de `StopButtonStyle`.
- `IconButton` com lavagem no hover, sempre com `help` e rótulo de acessibilidade (conforme).

**Proposta:**

- Trocar a família por estilos do sistema:

  | Hoje | Proposta |
  |---|---|
  | Primary | `.borderedProminent` |
  | Secondary | `.bordered` |
  | SubtleSignal | `.bordered` + `.tint(Theme.signal)`, só no popover |
  | Record | `.glassProminent` na barra, `.borderedProminent` antes do 26 |

- Apagar o tipo `.record`.
- `PageTitle` some onde há título de barra.
- `Notice`, `EmptyState`, `FormToggle` e `FormNote` ficam.

## 5. Mudanças por tela: iPhone

### 5.1 Biblioteca

**Arquivos:** `ios/Huske/UI/RootView.swift`, `ios/Huske/Library/LibraryView.swift`.

**Hoje:**

- `NavigationStack` com `.toolbar(.hidden, for: .navigationBar)`.
- `HomeHeader` próprio em `safeAreaInset(.top)`: logo, “Huske” e uma pílula de vidro do Mac, com um `LinearGradient` de fade.
- `RecorderPanel` em `safeAreaInset(.bottom)`.
- Lista `.plain` com `scrollContentBackground(.hidden)` e fundo canvas.
- Sem busca.

**Proposta:**

- Barra de navegação do sistema com título grande “Recordings” e `navigationSubtitle` (iOS 26) dizendo para onde vai: “Syncs to Studio MacBook Pro”.
- Sai `HomeHeader` com seu degradê. O logo sai da tela (pergunta 3).
- Barra de baixo em `safeAreaBar(edge: .bottom)`:
  - à esquerda, busca num botão de vidro (`.searchable` + `searchToolbarBehavior(.minimize)`);
  - no centro, o obturador: disco vermelho liso num anel, **sem vidro**, como na Câmera e no Gravador;
  - à direita, o Mac num botão de vidro com ponto de estado. Abre a folha do Mac com `matchedTransitionSource` + `navigationTransition(.zoom)`.
- Menus de contexto e deslizes já batem com o Adopting: Try Again no topo e no deslize da esquerda, Delete no fim e no deslize da direita. Ficam.
- `confirmationDialog`: hoje está preso à `List`. Prender à linha ou ao botão de origem, para o diálogo nascer de onde foi pedido (Adopting: “Specify the source of an action sheet”).

### 5.2 Gravador

**Arquivo:** `ios/Huske/UI/RecorderPanel.swift`.

**Hoje:** o obturador vira um deck com `glassSurface(tint: Brand.well…)`. Há degradês próprios por cima da lista, `sensoryFeedback` e um alerta para renomear.

**Proposta:**

- Deck em vidro regular **sem tinta**. A cor fica só no Stop.
- Raio concêntrico com os cantos da tela (`.rect(corner: .containerConcentric)`). Hoje é `Brand.radiusDeck` = 38.
- **Obturador → deck:** o disco encolhe até virar o quadrado de Stop (`matchedGeometryEffect`), e o vidro do deck se materializa em volta (`glassEffectTransition(.materialize)`).
- **Deck → mini transporte:** arrastar para baixo ou rolar a lista encolhe o deck num mini transporte com marca viva, título, relógio, Pause e Stop. Os dois dividem o `glassEffectID` num `GlassEffectContainer`; tocar reabre o deck.
- É o padrão do mini player da Música. Como o app não tem `TabView`, o mini transporte fica na `safeAreaBar`, não em `tabViewBottomAccessory`.
- Saem os degradês. A borda de rolagem é a da `safeAreaBar`.
- Mantém: o ramo para tamanhos de acessibilidade, os hápticos e a renomeação.

### 5.3 Transcrição

**Arquivo:** `ios/Huske/Library/RecordingDetailView.swift`.

**Hoje:** `ScrollView` com `PlayerWell` no meio do texto, título que aparece ao rolar, `ShareLink` + menu na barra, e “Copy” dentro do conteúdo.

**Proposta:**

- Na barra, um grupo de vidro com Copiar, Compartilhar e Mais. Voltar é o botão de vidro do sistema.
- O player sai do texto e flutua embaixo numa `safeAreaBar` com vidro: sempre à mão enquanto se lê.
- Tocar num tempo da margem pula para ele.
- Opcional no iOS 27: `toolbarMinimizeBehavior(.onScrollDown, for: .navigationBar)`.

### 5.4 Mac e pareamento

**Arquivos:** `ios/Huske/Pairing/MacSettingsView.swift`, `QRScannerView.swift`.

**Hoje:** folha com `.presentationBackground(Brand.canvas)`, `WellGroup` desenhados à mão e “Done” com fonte própria.

**Proposta:**

- `presentationDetents([.medium, .large])` sem `presentationBackground`. No iOS 26 a folha média já é vidro afastado das bordas e fica mais opaca ao crescer.
- Dentro, `Form` agrupado no lugar dos `WellGroup`.
- O scanner de QR continua escuro e em tela cheia. A cápsula de vidro com tinta preta é legítima ali, porque fica sobre vídeo.

### 5.5 Live Activity

**Arquivo:** `ios/HuskeLiveActivity/RecordingLiveActivity.swift`.

Continua no obsidiana, que já está certo. Só o botão Stop do Lock Screen ganha o mesmo quadrado arredondado do app. Sem selos e sem caixa alta.

### 5.6 Componentes

**Arquivos:** `ios/Huske/UI/Components.swift`, `ios/Huske/UI/Glass.swift`, `ios/Shared/Brand.swift`.

**Hoje:** `PrimaryButtonStyle`, `SecondaryButtonStyle`, `CompactPillButtonStyle` e `CircleIconButtonStyle` próprios (com contornos em degradê e sombras), além de `WellGroup` e `SectionLabel`.

**Proposta:**

- `.borderedProminent`, `.bordered` e `.glass` (este só nos botões flutuantes).
- `WellGroup` sai onde cabe um `Form` ou uma `List`.
- `SectionLabel` em caixa de frase, como cabeçalho de seção nativo.
- O fallback de vidro em `Glass.swift` hoje é `.regularMaterial` + contorno em degradê + sombra. Fica só `.regularMaterial` + linha fina, sem brilho.

## 6. Ícone do app

**Hoje:**

- Mac: PNG gerado por `macos/scripts/generate-icon.swift` e convertido em `.icns` por `build-app.sh`.
- iPhone: `AppIcon.appiconset` com um único PNG de 1024.
- Sem variantes escura, tingida ou transparente. Não existe `.icon` no repo.

**Proposta:** um `Huske.icon` do [Icon Composer](https://developer.apple.com/icon-composer), o mesmo para Mac e iPhone, em três camadas:

1. **Fundo:** cor lisa, `#F6F5F2` no claro e `#16181B` no escuro.
2. **Barra:** vermelho de sinal.
3. **Linhas:** as três (27 · 19 · 11, pontas redondas) num grupo, em tinta no claro e quase branco no escuro.

Sem sombra, brilho ou degradê no desenho: o sistema aplica reflexo, sombra e desfoque (Adopting: “Let the system handle applying masking, blurring, and other visual effects”). Conferir nas grades novas.

A tela 6 de `lg-movimento-a83c.html` mostra as variantes padrão, escura, tingida e transparente, em contexto claro e escuro.

**Build:**

- iOS: o `.icon` entra no target pelo XcodeGen (`ios/project.yml`).
- Mac: o empacotamento por SwiftPM precisa compilar o `.icon` com `actool`. **Não verifiquei** se o `actool` de linha de comando aceita `.icon`; é um spike da fase 0. Se não aceitar, o caminho de reserva é exportar do Icon Composer e manter o `.icns`.

## 7. Tokens

### 7.1 Raios e concentricidade

- Conteúdo mantém os raios do Mac (4/6/8/14 em `Theme.radius*`) e do iPhone (`Brand.radius*`) para linhas, poços e miniaturas.
- O que fica **dentro** de um contêiner de vidro ou junto a um canto de janela ou de tela usa `ConcentricRectangle` / `.rect(corner: .containerConcentric)`, em vez de um número:
  - poços do popover;
  - paleta;
  - deck e mini transporte;
  - player do iPhone.
- Controles do sistema ficam com o formato do sistema. Nada de `buttonBorderShape(.capsule)` global.
- Antes do 26, os mesmos lugares usam `RoundedRectangle` com o raio de hoje.

### 7.2 Materiais

1. **Vidro do sistema:** barras, folhas, popovers, menus, inspetor e barra lateral. Custo zero.
2. **Vidro próprio:** só a lista fechada de 2.3, sempre via `Glass.swift` (`glassSurface`, `GlassGroup`) e `Glass.regular`. `Glass.clear` nunca: não há mídia rica por trás. Tinta só no Record.
3. **Preenchimentos:** `Theme.selection`, `fill` e `well` para controles dentro do vidro e lavagens de hover.
4. `.regularMaterial` só no fallback de 14/15 e iOS 18.

### 7.3 Tipografia

- SF Pro na interface.
- New York para a fala.
- Mono só para tempo: margem de timecodes e relógios quando for o caso.
- Os relógios grandes usam SF Pro leve com `.monospacedDigit()`.
- Títulos de tela vão para `navigationTitle` / `navigationSubtitle`. Sai o `PageTitle` de 24 pt no conteúdo.
- Cabeçalhos de seção em caixa de frase. Botões em Title Case.

### 7.4 Acento e tinta

- `AccentColor` (Mac, `macos/Assets/Assets.xcassets`): hoje tem claro `#B4472F` e escuro `#D4644D`. **Falta alto contraste.** Sugestão: `#943722` no claro e `#E8806B` no escuro. O iPhone recebe o mesmo `AccentColor`.
- Vermelho de sinal só em:
  - o Record (`.glassProminent` tingido);
  - o `StateRing` e o ponto de gravação;
  - a barra da marca viva;
  - o Stop armado;
  - o obturador e o Stop do iPhone.
- Nenhuma outra tinta em vidro.
- Ícones da barra lateral: neutros, na cor do texto; a seleção é só por contraste, ink2 → ink (ver 4.1).

### 7.5 Movimento

| Token | Hoje | Proposta | Uso |
|---|---|---|---|
| `easeFast` | quint de saída, 0,16 s | mantém | hover, pressão, rótulo que some |
| `ease` | quint de saída, 0,24 s | mantém | troca de estado, inserção na lista, inspetor |
| `morph` | `.smooth(duration: 0.42)` | mantém; única animação de forma de vidro | Record → transporte, Stop armado, deck ↔ mini (iOS 0,45 s) |
| relógio | dígitos tabulares, troca seca | `.contentTransition(.numericText())` | Now, popover, deck, mini |
| medidor | `LiveMark` 20 Hz | mantém | barra da janela e mini transporte; nunca na barra de menus |
| Reduzir movimento | `motion()` troca molas por fade | mantém; vale para os morphs novos | troca direta com fade de 0,16 s; medidor e traço parados |

## 8. Acessibilidade

- **Reduzir transparência.**
  - O vidro do sistema fica mais fosco sozinho. O fallback `.regularMaterial` também.
  - O que é desenhado à mão e translúcido precisa de versão opaca quando `accessibilityReduceTransparency` estiver ligado: lavagens, preenchimentos no popover e o véu da paleta.
  - Hoje nenhuma vista lê essa preferência. A única preferência de acessibilidade lida fora do movimento é `accessibilityDifferentiateWithoutColor`, em `MacSettingsView`.
- **Aumentar contraste.**
  - O vidro do sistema fica predominantemente preto ou branco, com borda.
  - No iPhone, `Brand` já tem variantes `highLight`/`highDark`. No Mac, **`Theme` não tem**: `dynamicNSColor` só distingue `.aqua`/`.darkAqua`. Adicionar `.accessibilityHighContrastAqua` / `.accessibilityHighContrastDarkAqua`, como o Adopting pede para cores próprias (“an increased contrast option for each variant”).
  - `AccentColor` também precisa de alto contraste (7.4).
- **Reduzir movimento.**
  - Já é tratado: `motion()`/`withMotion()`, `LiveMark` parado, `Brand.ease` linear no iPhone.
  - Os morphs novos (Record → transporte, deck ↔ mini, obturador → Stop) viram troca direta com fade.
  - Nada de escala no toque com o ajuste ligado (iOS `Components.swift` já faz isso).
- **Aparência do Liquid Glass.**
  - 26.1: Clara ou Tingida (iOS em Tela e Brilho › Liquid Glass; Mac em Ajustes do Sistema › Aparência).
  - 27: controle deslizante do claro ao tingido.
  - Regras: texto sobre vidro sempre com `foregroundStyle(.primary/.secondary)` para receber vibração; nunca cor fixa sobre vidro; testar nas duas pontas.
- **Janela inativa (27).** `\.appearsActive`:
  - o vermelho de gravação fica, porque é estado;
  - lavagens e realces desenhados à mão se apagam.
- **VoiceOver.** Os rótulos atuais ficam. Todo item novo da barra precisa de rótulo (Adopting: “Provide an accessibility label for every icon”).
- **Teclado.** `List(selection:)` na barra lateral e em Transcripts traz navegação por setas e seleção múltipla.
- **Matriz de teste,** por plataforma, em claro e escuro:
  - padrão;
  - Reduzir transparência;
  - Aumentar contraste;
  - Reduzir movimento;
  - Tingido (26.1) e as duas pontas do controle deslizante (27);
  - texto grande (iOS).

## 9. Fallbacks: macOS 14/15 e iOS 18

O pacote declara `.macOS(.v14), .iOS(.v17)`, e o app de iPhone tem alvo 18.0. A CI compila com Xcode 16.4 / Swift 6.1, cujo SDK não tem nenhuma API de vidro.

Regras:

1. Toda API do 26 fica atrás de `#if compiler(>=6.2)` **e** `#available(macOS 26, iOS 26, *)`, com um ramo de material. `Glass.swift`, nas duas plataformas, já é o único lugar que faz isso. APIs novas entram lá:
   - `ConcentricRectangle`, `safeAreaBar`, `scrollEdgeEffectStyle`, `glassEffectID`, `glassEffectTransition`;
   - `sharedBackgroundVisibility`, `searchToolbarBehavior`, `buttonStyle(.glass)`.
2. **Nunca** `if #available` dentro de um `ToolbarContentBuilder`. Ramificar no nível da View, como `RecordToolbar` já faz:

```swift
struct RecordToolbar: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .primaryAction) { RecordControl() }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            content.toolbar { ToolbarItem(placement: .primaryAction) { RecordControl() } }
        }
        #else
        content.toolbar { ToolbarItem(placement: .primaryAction) { RecordControl() } }
        #endif
    }
}
```

3. APIs do 27 (`visibilityPriority` no iOS, `ToolbarOverflowMenu`, `.topBarPinnedTrailing`, `toolbarMinimizeBehavior(…, for: .navigationBar)`) só entram quando a CI tiver um SDK que as conheça. Até lá, ficam fora.
4. **Antes do 26:**
   - barras e folhas ficam como o sistema desenha no 14/15;
   - Record é `.borderedProminent` tingido;
   - o transporte é uma cápsula de `.regularMaterial` com linha fina;
   - o deck e o mini transporte do iPhone 18 usam `.regularMaterial`;
   - a borda de rolagem vira a barra do sistema com seu fundo padrão, **não** um degradê pintado.
5. Não definir `UIDesignRequiresCompatibility`. Hoje ele não existe, o que está certo.
6. `--render-screens` usa `ImageRenderer`, que não desenha vidro nem AppKit. A revisão visual dos morphs e das bordas de rolagem precisa de captura ao vivo num macOS 26/27 com a tela destravada.

## 10. Conformidade com Adopting Liquid Glass

Fonte: <https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass>. Uma linha por recomendação. “Hoje” é o branch `feat/improve-ui-ux`.

Legenda: ✅ segue · ◐ em parte · ✗ não segue · — não se aplica.

### Visual refresh

| Recomendação | Hoje | Proposta |
|---|---|---|
| Ver o app com Liquid Glass: compilar com o SDK novo | ◐ `build-app.sh` carimba a versão do SDK com `vtool` para o vidro acender; a CI (Xcode 16.4) nunca vê o vidro | manter o carimbo; revisar em captura ao vivo no 26/27 (9.6) |
| Usar componentes do sistema | ◐ split view, inspetor e `Form` são do sistema; seleção da barra lateral, lista de Transcripts e família de botões são próprias | `List(selection:)`, split view em Transcripts, estilos de botão do sistema (4.1, 4.5, 4.14) |
| Reduzir fundos próprios em controles e navegação | ✗ `HiddenToolbarBackground`, `SeamlessWindowChrome`, fundo canvas no inspetor; no iPhone, `.toolbar(.hidden)` + `HomeHeader` com degradê | remover todos (4.1, 4.4, 5.1) |
| Testar com ajustes de tela e acessibilidade | ◐ Reduzir movimento tratado; alto contraste só no iPhone; sem matriz | matriz de 8; `Theme` e `AccentColor` com alto contraste |
| Não exagerar no vidro | ◐ pouco vidro próprio, mas deck tingido e pílula do Mac no cabeçalho do iPhone | lista fechada (2.3); deck sem tinta; Mac vira botão `.glass` na barra de baixo |

### App icons

| Recomendação | Hoje | Proposta |
|---|---|---|
| Repensar o ícone, simplificado e equilibrado | ◐ a marca já é simples | mantém a geometria |
| Desenhar em camadas | ✗ PNG achatado | três camadas (6) |
| Compor no Icon Composer | ✗ sem `.icon` | `Huske.icon` para Mac e iPhone; spike de `actool` |
| Deixar o sistema aplicar efeitos | ◐ o PNG gerado não tem efeitos pesados, mas fica fixo | o sistema ilumina; variantes escura, tingida e transparente |
| Conferir nas grades novas | ✗ | conferir nas grades da Apple Design Resources |

### Controls

| Recomendação | Hoje | Proposta |
|---|---|---|
| Revisar aparência e dimensões dos controles | ✗ botões próprios com métricas fixas (`ControlSizeVariant`); `buttonBorderShape(.capsule)` global em Settings | estilos e tamanhos do sistema; sem forma global |
| Cor nos controles com sistema ou com claro/escuro/alto contraste | ◐ iPhone ok; Mac sem alto contraste em `Theme` e `AccentColor` | adicionar alto contraste (7.4, 8) |
| Evitar aperto e sobreposição; espaçamento padrão | ◐ grupo de Transcripts mistura segmentado e ícones | grupos limpos com `ToolbarSpacer(.fixed)` |
| Legibilidade com conteúdo rolando por baixo (`scrollEdgeEffectStyle`, `safeAreaBar`) | ✗ barra escondida e degradês pintados | borda do sistema; `.hard` na lista de Transcripts, `.soft` no documento; `safeAreaBar` no iPhone |
| Formas concêntricas (`rect(corners:)`, `ConcentricRectangle`) | ✗ raios fixos, poço do popover calculado à mão | 7.1 |
| Usar os novos estilos de botão (`.glass`, `.glassProminent`) | ◐ Record já é `.glassProminent` no 26; o resto é próprio | `.glassProminent` só no Record; `.glass` nos botões flutuantes do iPhone |

### Navigation

| Recomendação | Hoje | Proposta |
|---|---|---|
| Hierarquia clara, navegação separada do conteúdo | ◐ barra lateral ok; menu de microfone, ⓘ e ⋯ de Transcripts dentro do conteúdo; cabeçalho próprio no iPhone | controles sobem para a barra; barra de navegação do sistema no iPhone |
| Barra de abas que vira barra lateral (`sidebarAdaptable`) | — o iPhone não tem abas; o Mac já usa barra lateral | não adotar |
| Split views para barra lateral + inspetor | ◐ Now usa `NavigationSplitView` + `.inspector`; Transcripts é um `HStack` com coluna de 316 pt | split view em Transcripts (4.5) |
| Conferir área segura junto à barra lateral e ao inspetor | ✗ inspetor com fundo forçado `ignoresSafeAreaEdges: .all` | remover; respeitar a área segura |
| Estender conteúdo sob barra lateral e inspetor (`backgroundExtensionEffect`) | — sem imagem de destaque | não adotar: não há mídia para espelhar |
| Minimizar a barra de abas no iOS | — sem abas | no 27, avaliar `toolbarMinimizeBehavior` só na transcrição |

### Menus and toolbars

| Recomendação | Hoje | Proposta |
|---|---|---|
| Ícones padrão em itens de menu (seletores padrão) | ◐ Copy Text é botão próprio; o menu More não tem ações padrão | `.onCopyCommand` no documento; menus sem ícones (27) |
| Topo do menu de contexto = ações de deslizar | ✅ iPhone: Try Again no topo e no deslize esquerdo; Delete no fim e no deslize direito | manter; repetir no Mac quando a lista for nativa |
| Agrupar itens da barra por função | ◐ Record sozinho à esquerda; Transcripts num grupo misto | [mic · inspetor] [transporte]; [Copiar · Mais] [busca] [Record] |
| Ícones para ações comuns; não misturar texto e ícone no mesmo fundo | ✗ segmentado de texto junto de ícones | Original/Cleaned vira link “Show Original” |
| Rótulo de acessibilidade em todo ícone | ✅ `IconButton` e transporte rotulados | manter em todo item novo |
| Auditar personalizações da barra | ✗ `SeamlessWindowChrome`, `HiddenToolbarBackground` | remover |
| Esconder o item inteiro, não a view dentro dele | ✅ o grupo de Transcripts entra com `if` em volta do item | manter |

### Windows and modals

| Recomendação | Hoje | Proposta |
|---|---|---|
| Aceitar qualquer tamanho de janela | ◐ janela principal com mínimo de 880×580 e coluna fixa de 316 pt; Settings fixo em 680×620 | colunas com mín./ideal/máx.; Settings redimensionável na altura |
| Split views para redimensionar colunas | ✗ Transcripts feito à mão | 4.5 |
| Layout guides e áreas seguras | ◐ a renderização offscreen usa `padding(.top, 52)`; o caminho ao vivo usa áreas seguras | manter o ao vivo; tirar números mágicos quando o cromo for do sistema |
| Conferir conteúdo junto às bordas das folhas | ◐ folhas do Mac com larguras fixas; folha do Mac no iPhone sem detents | conferir cantos; `presentationDetents` no iPhone |
| Auditar fundos de folhas e popovers | ✗ `.background(Theme.canvas)` nas folhas do Mac; `presentationBackground` no iPhone; botões brancos com sombra no popover | remover fundos; preenchimentos no popover |
| Dar origem às action sheets | ✗ `confirmationDialog` do iPhone preso à `List` | prender à linha ou ao botão |

### Organization and layout

| Recomendação | Hoje | Proposta |
|---|---|---|
| Cabeçalhos de seção em title-style | ✗ por escolha: caixa de frase (`Section("On this Mac")`) | **desvio documentado**: manter caixa de frase como voz do produto. Desde o 26 o sistema não força maiúsculas, então o texto aparece como escrito. Pergunta 6 |
| Usar `Form(.grouped)` | ◐ Settings sim, mas com fundo escondido e canvas; folha do Mac no iPhone com `WellGroup` | `Form` puro nos dois |

### Search

| Recomendação | Hoje | Proposta |
|---|---|---|
| Conferir o teclado ao ativar a busca (iOS) | — o iPhone não tem busca | adicionar `.searchable` e testar a subida do campo com o teclado |
| Abas de busca semânticas (`Tab(role: .search)`) | — sem abas | não se aplica |

### Platform considerations

| Recomendação | Hoje | Proposta |
|---|---|---|
| watchOS / tvOS | — | — |
| Combinar vidro próprio em `GlassEffectContainer` | ◐ `GlassGroup` existe nas duas plataformas, mas o Record não morfa como um vidro só | Record + transporte num contêiner com `glassEffectID`; deck ↔ mini idem |
| Medir desempenho | ◐ medições de RAM/CPU existem para o engine, não para o app com vidro | Instruments no 26/27 com `LiveMark` a 20 Hz + vidro; orçamento de CPU parado e gravando |
| `UIDesignRequiresCompatibility` só para adiar | ✅ não está definido | não definir |

## 11. Plano por fases (impacto × esforço)

### Fase 0: spikes, 1 a 2 dias

1. **Record/transporte como um vidro só na barra.** `sharedBackgroundVisibility(.hidden)` + `glassEffectID` no macOS 26 e 27. Conferir hover, menu de excesso e foco. Se brigar com o vidro da barra, a reserva é manter o vidro da barra e trocar o conteúdo com fade.
2. **Transcripts em três colunas** com os painéis Now e iPhone em duas (opção A) versus `HSplitView` no detalhe (opção B).
3. **`actool` + `.icon` no `build-app.sh`.**
4. **Fundo real do `MenuBarExtra(.window)`** no 26/27.

### Fase 1: alto impacto, baixo esforço (“deixar o sistema desenhar”)

1. Remover `SeamlessWindowChrome`, `HiddenToolbarBackground`, o fundo do inspetor, os fundos das folhas do Mac e o `presentationBackground` do iPhone.
2. Em Settings, remover `scrollContentBackground(.hidden)`, o canvas e o `buttonBorderShape(.capsule)`.
3. `List(selection:)` na barra lateral; Settings sai do pé.
4. `Theme` e `AccentColor` com alto contraste.
5. Popover: preenchimentos no lugar de `SecondaryButtonStyle` e `SubtleSignalButtonStyle` sobre vidro; raios concêntricos.
6. Transcripts: sai o segmentado da barra, entra o link “Show Original”; `.onCopyCommand`.
7. Menus: Pause/Resume Recording, Show Original e Copy Transcript.
8. Dock: tirar o “REC”, conforme a resposta da pergunta 5.
9. Ações de notificação em Title Case.

### Fase 2: alto impacto, esforço médio

1. Record e transporte na ponta direita com morph de um vidro só (depois do spike).
2. Microfone e inspetor na barra; `navigationTitle`/`navigationSubtitle`; `PageTitle` sai do conteúdo.
3. iPhone:
   - barra de navegação com título grande e subtítulo;
   - sai `HomeHeader` e saem os degradês;
   - `safeAreaBar` embaixo com busca, obturador e Mac;
   - `.searchable` com `searchToolbarBehavior(.minimize)`.
4. iPhone: deck sem tinta + mini transporte; obturador → Stop.
5. iPhone: transcrição com grupo de vidro na barra e player em `safeAreaBar`.
6. iPhone: folha do Mac com detents e `Form`; `confirmationDialog` com origem.

### Fase 3: impacto médio, esforço médio a alto

1. Transcripts com lista nativa em split view; bordas `.hard` e `.soft`.
2. Trocar a família de botões própria por estilos do sistema: 31 usos no Mac; Primary, Secondary, CompactPill e CircleIcon no iPhone.
3. `Huske.icon` com variantes; ajustes de build no Mac e no iPhone.
4. Passada de raios concêntricos.

### Fase 4: acabamento

1. Relógios com `.numericText()`.
2. `appearsActive` (27).
3. `.interactive()` no Mac (27).
4. `visibilityPriority` (macOS 26.1+).
5. Opcional: `toolbarMinimizeBehavior` na transcrição do iPhone (27).
6. Matriz de acessibilidade completa e Instruments.
7. Atualizar `DESIGN.md` e reescrever `PRODUCT.md` (ver o apêndice).

## 12. Riscos e perguntas em aberto

### Riscos

- **CI cega para o vidro.** Com Xcode 16.4, nada do 26 compila nem aparece. Erros de ramificação só surgem num Xcode 26+. Precisa de um job extra ou de disciplina local.
- **Revisão visual difícil.** `--render-screens` não desenha vidro nem AppKit, e a captura ao vivo falha com a tela travada.
- **Morph na barra.** Vidro próprio dentro de um item de barra pode destoar dos itens do sistema (altura, hover, menu de excesso). A fase 0 decide.
- **Três colunas só para um painel.** A split view é da janela. Trocar entre duas e três colunas ao mudar de painel pode animar mal. Por isso existe a opção B.
- **27 em movimento.** Barra lateral de ponta a ponta, barra uniforme e o controle de transparência ainda podem mudar em versões pontuais. Os nomes exatos dos ajustes não foram verificados.
- **Identidade do canvas.** Sem a janela pintada, o cinza do sistema aparece na barra de título e na barra lateral. O canvas `#FCFCFD` fica só no conteúdo. É uma mudança visível de identidade, ainda que pequena.
- **Desempenho.** Vidro + `LiveMark` a 20 Hz + traço ao vivo. RAM e CPU são prioridade neste produto; medir antes de ligar `.interactive()` em tudo.

### Perguntas para decidir

Proposta aprovada em 2026-12-21. Onde o usuário não respondeu, valem os padrões da proposta:

1. **Record à direita**: coordenada estável, conforme a HIG.
2. **Ícones da barra lateral**: seleção só por contraste, como no Linear (4.1). Decidido pelo usuário.
3. **Topo do iPhone**: sem logo e sem “Huske”; o título é “Recordings”.
4. **Transcripts**: testar as três colunas (opção A). Se trocar entre duas e três colunas animar mal, usar a lista nativa no detalhe (opção B).
5. **Dock enquanto grava**: um ponto vermelho, sem texto.
6. **Cabeçalhos de seção**: caixa de frase, desvio consciente do Adopting.
7. **Seleção da barra lateral**: não usar a seleção nativa da lista. Fica a pílula neutra desenhada à mão (4.1). Decidido pelo usuário.
8. **Busca no iPhone**: entra na fase 2.

### Não verificado

- Raios de janela do macOS 27 e o nome exato do controle de transparência.
- Se inspetores também vão de ponta a ponta no 27.
- Como o vidro interativo se comporta no Mac.
- O fundo exato do `MenuBarExtra(.window)`.
- O suporte do `actool` de linha de comando a `.icon`.
- Os detalhes de adoção em apps de terceiros (Halide, Ivory e outros) e o layout da Música no Mac. Na página de princípios eles aparecem como referência de uso geral, não como fato verificado.

## 13. Fontes

**Apple: documentação e HIG**

- [Liquid Glass (visão geral)](https://developer.apple.com/documentation/technologyoverviews/liquid-glass)
- [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- HIG: [Materials](https://developer.apple.com/design/human-interface-guidelines/materials), [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [Menus](https://developer.apple.com/design/human-interface-guidelines/menus), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets), [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields), [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Color](https://developer.apple.com/design/human-interface-guidelines/color), [Motion](https://developer.apple.com/design/human-interface-guidelines/motion)
- APIs (disponibilidade conferida nos JSON de documentação da Apple): `glassEffect(_:in:)`, `GlassEffectContainer`, `glassEffectID`, `glassEffectUnion`, `glassEffectTransition`, `Glass.interactive(_:)` (iOS/macOS 26); `ConcentricRectangle`, `safeAreaBar`, `scrollEdgeEffectStyle`, `ToolbarSpacer`, `sharedBackgroundVisibility`, `buttonSizing`, `backgroundExtensionEffect` (26); `visibilityPriority` (iOS 27, macOS 26.1); `ToolbarOverflowMenu`, `.topBarPinnedTrailing` (iOS 27); `navigationSubtitle` (iOS 26, macOS 13); `ControlSize.extraLarge`
- [Icon Composer](https://developer.apple.com/icon-composer)
- [Apple Design Resources](https://developer.apple.com/design/resources/)
- [Galeria do novo design (2026)](https://developer.apple.com/design/new-design-gallery-2026)

**Apple: vídeos**

- WWDC25: [219 Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/), [356 Get to know the new design system](https://developer.apple.com/videos/play/wwdc2025/356/), [323 Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/), [310 Build an AppKit app with the new design](https://developer.apple.com/videos/play/wwdc2025/310)
- WWDC26: [269 What’s new in SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269/)

**Imprensa e análise**

- [Apple Design Awards 2026](https://www.apple.com/newsroom/2026/06/apple-reveals-winners-of-the-2026-apple-design-awards/): Moonlitt (Interação) e Tide Guide (Visual) citados pela integração com Liquid Glass
- [mjtsai: Golden Gate sidebars and toolbars](https://mjtsai.com/blog/2026/06/09/golden-gate-sidebars-and-toolbars/)
- [MacStories: macOS 27 review](https://www.macstories.net/stories/macos-27-the-macstories-review/2/)
- [MacRumors: Liquid Glass no iOS 27](https://www.macrumors.com/2026/06/10/how-liquid-glass-is-changing-in-ios-27)
- [9to5Mac: macOS 27 e mais controle sobre o Liquid Glass](https://9to5mac.com/2026/09/22/macos-27-gives-you-more-control-over-liquid-glass/)
- [9to5Mac: mudanças do Golden Gate](https://9to5mac.com/2026/06/09/macos-27-golden-gate-includes-these-changes-that-tahoe-critics-will-appreciate/)
- [MacRumors: ajuste Clara/Tingida do 26.1](https://www.macrumors.com/2025/10/20/ios-26-1-liquid-glass-toggle/)

## Apêndice: documentos desatualizados

`PRODUCT.md`, no branch `feat/improve-ui-ux`, ainda descreve a direção anterior:

- a lanterna âmbar;
- eyebrows em mono;
- “Monospace is voice”.

Isso contradiz o `DESIGN.md` (“Água parada”) e esta proposta. Quem implementar deve tratar o `DESIGN.md` como fonte e reescrever o `PRODUCT.md` na fase 4. O `DESIGN.md` também chama o deck do iPhone de “tinted Liquid Glass”; com esta proposta ele passa a ser vidro regular sem tinta.
