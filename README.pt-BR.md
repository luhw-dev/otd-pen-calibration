# otd-pen-calibration

Calibração de posição da caneta para o [OpenTabletDriver](https://opentabletdriver.net),
com um app de medição que ajusta a correção ao seu próprio painel.

Construído e medido numa **XPPen Artist Ultra 16 no macOS**. O método é geral; o código
hoje pressupõe esse hardware — veja [Premissas de hardware](#premissas-de-hardware) antes
de tentar em outro.

[Read in English](README.md)

## O que tem aqui

| Filtro | O que faz |
|---|---|
| **Full Calibration** | Corrige X e Y no painel inteiro a partir de nove alvos medidos. É este que se usa. |
| Eraser: Disable Tilt | Zera a inclinação enquanto a borracha está encostada; não mexe na ponta, na pressão nem na posição. |
| Left / Right Calibration | Correções antigas de um eixo só, perto de cada borda. Substituídas pela Full Calibration, que as desliga ao ser instalada. |

Além do `Calibrar Tela XP-Pen.app`, que mede o seu painel e instala o resultado.

## Como a calibração funciona

Você encosta a ponta física da caneta em nove cruzes, a 4%, 50% e 96% da largura e 8%,
50% e 92% da altura — três toques em cada. Depois a correção é conferida em mais cinco
toques nos cantos e no centro, e desfeita automaticamente se não passar.

**Três toques, mediana.** Um toque só leva o tremor da mão direto para a calibração. A
mediana de três sobrevive a um toque solto, que uma média absorveria sem ninguém ver.
Toques no mesmo alvo espalhados por mais de 3% da tela são descartados e pedidos de novo.

**Ajuste por mínimos quadrados, não malha.** Interpolar numa malha de triângulos reproduz
exatamente cada ponto medido — inclusive o tremor de cada um — e deixa uma mudança de
inclinação em cada aresta de triângulo, que aparece como quebra em traços diagonais
lentos. Em vez disso, o deslocamento é ajustado como polinômio em `(x − 0,5, y − 0,5)`.
Nove medidas distribuídas em três ou seis incógnitas: o tremor se dilui, a correção é
suave em todo lugar, e continua valendo além da grade medida em vez de congelar na borda.

**A curvatura precisa se justificar.** Uma quadrática tem liberdade para perseguir um
toque ruim: sua alavancagem num ponto de canto é 0,81, contra 0,44 de um plano. Por isso
os termos curvos só ficam quando um teste F mostra que eles explicam mais do que o tremor
explicaria por acaso (F(3,3) > 9,28, p < 0,05). Cada eixo decide sozinho.

Foi assim em medições reais do mesmo painel:

| | um toque por alvo | três toques, mediana |
|---|---|---|
| X | F = 1,3 → plano, resíduo 0,52 px | **F = 13,4 → curvo, resíduo 0,16 px** |
| Y | F = 5,4 → plano, resíduo 0,60 px | F = 0,6 → plano, resíduo 0,50 px |

O painel curva, sim, na horizontal. Com um toque por alvo o tremor escondia isso e o teste
recusou, corretamente; com três deu para provar. As duas sessões estão em
[`examples/`](examples).

A correção vale para os dois lados da caneta: a geometria do painel é a mesma sob a ponta
e sob a borracha.

## Premissas de hardware

O método não depende de uma mesa específica. O código, do jeito que está, pressupõe:

| Onde | Pressupõe |
|---|---|
| `FullCalibration/FullCalibration.cs` | Relatórios da mesa vão até `69001 × 38795` |
| `CalibrateFull.swift` | Tela chamada `MD160UH`, com `1920 × 1080` pontos |
| `calibration-control-full.py` | Perfil do OpenTabletDriver chamado `XP-Pen Artist Ultra 16` |
| `calibration-control-full.py` | Área da mesa `345,005 × 193,975 mm`, mapeada numa tela `1920 × 1080` em `(960, 1402)` |

A checagem de área é proposital: pontos de calibração só significam algo no mapeamento em
que foram medidos, então o script se recusa a calibrar ou restaurar se ele tiver mudado.
Para outra mesa, troque esses valores pelos do seu dispositivo e perfil.

## Requisitos

- macOS 13 ou posterior em Apple Silicon
- OpenTabletDriver 0.6.7
- SDK do .NET 8
- Python 3
- Xcode Command Line Tools

## Compilar

Os plugins compilam contra o `OpenTabletDriver.Plugin.dll` da sua instalação do
OpenTabletDriver. O local padrão é `~/Applications/OpenTabletDriver.app`. Se o seu estiver
em outro lugar, copie `Local.props.example` para `Local.props` e ajuste o caminho, ou passe
na linha de comando:

```sh
dotnet build FullCalibration/FullCalibration.csproj -c Release \
  -p:OtdAssemblies=/Applications/OpenTabletDriver.app/Contents/MacOS
```

Instale o plugin e reinicie o OpenTabletDriver, que só carrega plugins ao iniciar:

```sh
mkdir -p ~/Library/Application\ Support/OpenTabletDriver/Plugins/FullCalibration
cp FullCalibration/bin/Release/net8.0/FullCalibration.dll \
   ~/Library/Application\ Support/OpenTabletDriver/Plugins/FullCalibration/
```

Compile os apps de medição em `~/Applications`:

```sh
./build.sh
```

Os apps rodam os scripts de controle a partir deste checkout; o `build.sh` grava o caminho
dentro de cada app. Os scripts acham o console do OpenTabletDriver em `/Applications`,
`~/Applications`, ou numa pasta com versão no nome dentro de `~/Applications`; defina
`OTD_CLI` para apontar para outro lugar.

## Calibrar

Abra o **Calibrar Tela XP-Pen** e:

1. **Segure a caneta como você desenha.** A inclinação desloca onde a mesa lê a ponta, e a
   calibração aprende o ângulo em que você mediu.
2. **Olhe para a ponta física, não para o cursor.** A correção fica desligada durante a
   medição, então o cursor vai aparecer visivelmente fora do alvo. É esperado.
3. Toque três vezes em cada cruz, depois uma vez em cada uma das cinco cruzes de verificação.

A verificação passa com erro rms de até 2,5 px e nenhum ponto acima de 5 px. Se falhar, as
configurações anteriores são restauradas.

Se o app for encerrado à força no meio da calibração, desfaça as configurações temporárias
com:

```sh
python3 calibration-control-full.py rollback
```

## Não perca a sua calibração

**A janela do OpenTabletDriver sobrescreve a calibração.** Ela guarda uma cópia própria
das configurações na memória e grava de volta ao sair — substituindo uma calibração que
tenha sido salva nesse meio-tempo. Não dá para simplesmente fechá-la durante a calibração,
porque o daemon roda como processo filho dela.

Então: **depois de calibrar, feche e reabra o OpenTabletDriver.**

Toda calibração aprovada também é salva em `calibration-installed.json`, e pode ser
conferida e reinstalada a qualquer momento:

```sh
python3 calibration-control-full.py verify    # ainda está instalada?
python3 calibration-control-full.py restore   # reinstala a aprovada
```

O `restore` devolve os pontos salvos às configurações atuais sem desfazer mais nada que
você tenha mudado depois. Calibrações são específicas de um painel, por isso o
`calibration-installed.json` e as sessões de medição ficam fora do git.

## Testes

```sh
dotnet run --project tests/Tests.csproj -c Release
```

Os testes da Full Calibration conferem que deslocamento uniforme, distorção afim e
curvatura real são reproduzidos, inclusive fora da grade medida; que um toque tremido é
suavizado em vez de adotado e não compra o modelo curvo; que as medições reais com um
toque por alvo continuam resolvendo para um plano; e que os dois lados da caneta são
corrigidos enquanto pressão, inclinação e botões passam intactos.

## Limitação conhecida: inclinação

Duas calibrações do mesmo painel, feitas no mesmo dia, discordaram entre si em 2,15 px na
média e 3,72 px no pior ponto — várias vezes o resíduo de cada uma. Essa é a assinatura de
um deslocamento que depende do quanto a caneta está inclinada: a mesa detecta uma bobina
que fica acima da ponta, então a posição reportada muda quando o ângulo muda.

Nenhuma correção só de posição resolve isso, porque não depende de onde a caneta está. É a
próxima coisa a medir. Até lá, calibre segurando a caneta como você desenha.

## Licença

MIT — veja [LICENSE](LICENSE) e [NOTICE](NOTICE). Sem vínculo com a XPPen nem com o
projeto OpenTabletDriver.
