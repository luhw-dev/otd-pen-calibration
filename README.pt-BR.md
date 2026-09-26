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
| **Tilt Compensation** | Corrige o jeito de segurar a caneta: onde o olho vê a ponta muda com a pegada. Medida pelo mesmo app; veja [Inclinação](#inclinação). |
| Eraser: Disable Tilt | Zera a inclinação enquanto a borracha está encostada; não mexe na ponta, na pressão nem na posição. |
| Left / Right Calibration | Correções antigas de um eixo só, perto de cada borda. Substituídas pela Full Calibration, que as desliga ao ser instalada. |

Além do `Calibrar XP-Pen.app`, um app só que mede o seu painel e instala o resultado, confere
a borda de cima e cada pegada, e troca entre as versões guardadas da calibração.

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
| `App/main.swift` | Tela chamada `MD160UH`, com `1920 × 1080` pontos |
| `calibration-control-full.py` | Perfil do OpenTabletDriver chamado `XP-Pen Artist Ultra 16` |
| `calibration-control-full.py` | Área da mesa `345,005 × 193,975 mm`, mapeada numa tela `1920 × 1080` |

A checagem de área é proposital: pontos de calibração só significam algo no mapeamento em
que foram medidos, então o script se recusa a calibrar ou restaurar se a área da mesa ou o
tamanho da tela tiverem mudado. A posição da tela no desktop não conta: o filtro corrige em
coordenadas da mesa, antes do mapeamento, então reorganizar os monitores não a invalida.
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

Compile e instale os dois plugins e reinicie o OpenTabletDriver, que só carrega plugins ao iniciar:

```sh
for plugin in FullCalibration TiltCompensation; do
  dotnet build $plugin/$plugin.csproj -c Release
  mkdir -p ~/Library/Application\ Support/OpenTabletDriver/Plugins/$plugin
  cp $plugin/bin/Release/net8.0/$plugin.dll \
     ~/Library/Application\ Support/OpenTabletDriver/Plugins/$plugin/
done
```

Compile o app de calibração em `~/Applications`:

```sh
./build.sh
```

O app roda o script de controle a partir deste checkout; o `build.sh` grava o caminho
dentro do app. O script acha o console do OpenTabletDriver em `/Applications`,
`~/Applications`, ou numa pasta com versão no nome dentro de `~/Applications`; defina
`OTD_CLI` para apontar para outro lugar.

## Calibrar

Abra o **Calibrar XP-Pen** e escolha **Calibrar a tela inteira**. São três etapas:

1. **Inclinação** — três cruzes no meio do painel, cinco toques rápidos em cada, cada toque
   com a caneta inclinada para um lado (em pé, para você, para o topo, para a esquerda,
   para a direita), uns 30 a 45°. Não deite a caneta: passando de 60° a mesa para de medir
   a inclinação e às vezes nem registra o toque.
2. **Posição** — as nove cruzes, três toques em cada, **segurando a caneta como você
   desenha**. Essa pegada vira a referência: nela a correção de inclinação é zero.
3. **Verificação** — cinco cruzes, um toque em cada, do jeito que você desenha.

O tempo todo, **olhe para a ponta física** e mire como você a enxerga. O cursor fica
escondido durante a medição: ele aparece onde a caneta lê, que é justamente o desvio sendo
medido, e cobriria a cruz.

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
`calibration-installed.json`, as versões guardadas e as sessões de medição ficam fora do git.

### Versões

Toda calibração que já foi instalada fica guardada em `calibrations/`, numerada, para você
poder voltar a ela se uma mais nova sair pior:

```sh
python3 calibration-control-full.py versions        # lista; * marca a instalada
python3 calibration-control-full.py use 1           # instala a versão 1
python3 calibration-control-full.py save "uma nota" # guarda a que está instalada agora
```

Trocar não perde nada: tanto o `use` quanto uma calibração nova guardam antes a que estava
instalada. Uma versão é o conjunto dos pontos de posição e da correção de inclinação, porque
cada um foi medido com o outro; só eles mudam, o resto das configurações fica como está.

## Testes

```sh
dotnet run --project tests/Tests.csproj -c Release
```

Os testes da Full Calibration conferem que deslocamento uniforme, distorção afim e
curvatura real são reproduzidos, inclusive fora da grade medida; que um toque tremido é
suavizado em vez de adotado e não compra o modelo curvo; que as medições reais com um
toque por alvo continuam resolvendo para um plano; e que os dois lados da caneta são
corrigidos enquanto pressão, inclinação e botões passam intactos. Os testes da Tilt
Compensation conferem que ela não faz nada antes de medida, nunca corrige a pegada de
referência, deixa a borracha em paz, esmaece perto das bordas e grava as leituras cruas.

## Inclinação

Segurar a caneta de outro jeito muda onde ela cai em até uns 4 px. O que foi medido neste
painel, e o que isso significa para o desenho da correção:

- **A leitura da mesa quase não depende da inclinação.** Com a ponta parada e a caneta
  girando até ±60°, a posição informada não acompanhou o ângulo. O que muda com a pegada é
  onde o *olho* vê a ponta: paralaxe pelo vidro e a ponta cônica encostando pela lateral.
  Por isso a correção é ajustada em toques mirados numa cruz com pegadas diferentes, não
  com a ponta parada.
- **A correção é a mesma na tela toda.** Uma versão que variava com a posição no painel
  não foi melhor na validação cruzada deixando um lugar de fora.
- **A inclinação satura em 60°.** Além disso o ângulo é desconhecido, e toques assim ficam
  fora do ajuste.
- **A menos de uns 16 mm de uma borda a mesa congela um eixo da inclinação** (X perto das
  laterais, Y perto do topo e de baixo) no último valor. Esse valor costuma continuar certo
  — um traço que entra na borda mantém a pegada —, então é usado como está, e só nos
  últimos 14 a 10 mm a correção desliza para a pegada de referência.

A correção é `M · (f(lean) − f(referência))`, com `f` linear e quadrática na inclinação
horizontal do corpo da caneta, para inclinar para você e para longe poderem diferir. Neste
painel ela levou a diferença entre pegadas de uns 3,2 px para 1,5–2 px, perto da precisão
com que se mira um toque. O **Conferir as pegadas** do app mede isso pegada por pegada, no
centro e perto de cada borda, sem mudar nada.

## Licença

MIT — veja [LICENSE](LICENSE) e [NOTICE](NOTICE). Sem vínculo com a XPPen nem com o
projeto OpenTabletDriver.
