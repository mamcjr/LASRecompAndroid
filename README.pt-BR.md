# LAS Recomp para Android

[English](README.md) | **Português**

[![Discord](https://img.shields.io/badge/Discord-Mamcjr%20Ports-5865F2?logo=discord&logoColor=white)](https://discord.gg/XvfThEkx8S) [![PlayPorted](https://playported.com/badge.svg)](https://playported.com/ports/3265-the-legend-of-zelda-links-awakening/)

> [!WARNING]
> **Este projeto está indo para o [ReAwakening](https://github.com/peiikai/LASRecomp).** Após uma conversa com o
> peiikai, autor do projeto original, o LASRecompAndroid está sendo descontinuado e será absorvido pelo ReAwakening
> (antigo LAS Recomp), do próprio peiikai, que já roda no Android. **A 0.5.15 é a última versão daqui: as próximas
> sairão no [repositório do peiikai](https://github.com/peiikai/LASRecomp/releases).** A mudança é acompanhada em
> [peiikai/LASRecomp#1067](https://github.com/peiikai/LASRecomp/issues/1067).
>
> **Antes de trocar, [exporte os seus saves](#importar-e-exportar-saves)** e guarde o ZIP fora do app (em Downloads,
> por exemplo). Um app não instala por cima do outro, e desinstalar este apaga os saves e os arquivos do jogo. O
> ReAwakening importa esse ZIP nas versões nightly e, nas releases, a partir da 0.7 (a 0.6.4 ainda não importa).

Um port para Android do **[LAS Recomp](https://github.com/peiikai/LASRecomp)**, de peiikai: uma recompilação
estática de *The Legend of Zelda: Link's Awakening* (Nintendo Switch, 2019). Como no projeto original, isto **não é
emulação**: o código do Switch vira código ARM64 nativo, e os gráficos do jogo (NVN) são traduzidos para Vulkan.
Para as versões de PC (Windows, macOS, Linux), os recursos e o randomizer, veja o
[repositório original](https://github.com/peiikai/LASRecomp).

> [!IMPORTANT]
> Assim como o original, este port foi feito quase inteiramente com IA: começou com Claude (Opus 5.5,
> da Anthropic, via Claude Code), com desenvolvimento posterior auxiliado por **GPT Astra** e **GPT Sol 6.1**
> (OpenAI, via Codex), dirigido, testado e revisado por uma pessoa. Você executa o código por sua conta.

> [!WARNING]
> **Experimental.** Baixe o APK na página de [Releases](https://github.com/mamcjr/LASRecompAndroid/releases): todo o
> resto (os seus arquivos do jogo, o código do jogo, o driver) é configurado pelo próprio app, no celular. O plano
> completo, o estado de cada fase e as medições estão em [docs/ANDROID-PORT.md](docs/ANDROID-PORT.md).

> [!NOTE]
> **Nenhum arquivo do jogo está incluído**, e o app não contém nada do jogo. Você precisa da sua própria cópia,
> obtida legalmente, dos arquivos extraídos de *Link's Awakening* **v1.0.0, v1.0.1 ou v1.1.0**. Não serão dadas
> instruções de como obtê-los.

## Apoie o projeto

Se quiser apoiar o desenvolvimento deste port, você pode patrociná-lo pelo GitHub, pelo Ko-fi, pelo Buy Me a
Coffee ou via **Pix**. O apoio é totalmente opcional: todas as versões continuam gratuitas e iguais para todos, sem nada exclusivo
para quem apoia.

A meta atual do projeto é adquirir um **POCO X7 Pro (US$ 455)**, um celular de teste equipado com processador MediaTek Dimensity e GPU Mali para facilitar testes locais e otimizar o desempenho dos ports (BOTWRecompAndroid, TOTKDroid, LASRecompAndroid e Swap2-Native). O selo abaixo mostra o total arrecadado somando todas as plataformas; eu atualizo à mão.

[![Meta POCO X7 Pro](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2Fmamcjr%2FBOTWRecompAndroid%2Fmain%2F.github%2Fdonation-goal.json&query=%24.raised&prefix=%24&color=2EA043&logo=xiaomi&logoColor=white&label=Meta%20POCO%20X7%20Pro&suffix=%20%2F%20%24455)](https://github.com/mamcjr/BOTWRecompAndroid/blob/main/.github/donation-goal.json)

[![Patrocine pelo GitHub](https://img.shields.io/badge/Patrocine-pelo%20GitHub-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/mamcjr)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-mamcjr-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/mamcjr)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-mamcjr-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/mamcjr)
[![Pix](https://img.shields.io/badge/Pix-Chave%20Aleat%C3%B3ria-32BCAD?logo=pix&logoColor=white)](#apoie-o-projeto)

> **Chave Pix (chave aleatória):** `6c326b56-6caf-4c3a-bcf7-1fa8ad2abd16`

## Novidades da 0.5.15

Um 1% Low opcional no overlay de desempenho.

[Baixe o APK de preview v0.5.15](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.15).

- **1% Low**: a taxa do 1% de quadros mais lentos do jogo nos últimos 10 s, que cai com os engasgos que a média esconde. Vem desligado; ligue em Vídeo > Ajustes do overlay. Aparece nos estilos completo e resumido.

Validação: num Redmi Note 12 Pro+ (Mali-G68), os estilos completo e resumido, e o valor recomeçando depois do menu e do segundo plano.

## Novidades da 0.5.14

Um overlay de desempenho novo, igual ao dos meus outros ports, e mais três otimizações para o Adreno 5xx do ES-Six.

[Baixe o APK de preview v0.5.14](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.14).

- **Overlay de desempenho**: o visual dos meus outros ports (completo, resumido e um novo estilo só com o FPS; um toque duplo alterna entre eles), um selo laranja para o driver escolhido por você, fundo de 0 a 100% (texto com contorno quando ele é fraco) e o FPS colorido de verde, amarelo ou vermelho conforme o FPS escolhido.
- **Adreno 5xx** (do ES-Six, #33, #39, #42): passadas de limpeza juntadas, constantes do compilador embutidas nos shaders e a conversão de meia precisão da própria GPU nos mapas de sombra, cerca de 0,5 a 1 ms por quadro cada no Adreno 540. Não testado aqui.

Validação: no POCO F7 Ultra, os três estilos do overlay, o fundo, o FPS colorido e o selo do Turnip dentro do jogo. As mudanças do Adreno 5xx foram medidas pelo contribuidor num OnePlus 5.

## Novidades da 0.5.13

Uma tela inicial e configurações com layout novo, o primeiro suporte às GPUs Adreno 5xx, uma correção de iluminação na Mali e várias melhorias dos meus outros ports.

[Baixe o APK de preview v0.5.13](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.13).

- **Layout novo**: a tela inicial, as páginas de configuração e o menu do jogo usam cartões de opção que cabem em telas de 16:9 a 21:9; o controle passa de um cartão inteiro para outro.
- **Adreno 5xx** (do ES-Six, #26, #29, #30, #40): o jogo abre e desenha corretamente no driver Vulkan 1.0/1.1 da Qualcomm (Adreno 540), com otimizações só para essa GPU. Ainda é lento nela; não testado aqui.
- **Luz na Mali** (#2, encontrado pelo ES-Six no #27): as luzes em casas e masmorras não são mais lidas como zero na maioria dos quadros.
- **Dos meus outros ports**: aviso de fechamento na próxima abertura, "Escolher driver" no toque longo do ícone, variáveis do driver, Esperar a tela (FIFO), vibração do controle, zonas mortas dos analógicos, tamanho e itens do overlay, 60→30 fps enquanto o celular está quente demais, limite de pipelines na Mali e em celulares de 6 GB, e mais (veja as notas da versão).

Validação: no POCO F7 Ultra, o layout novo em 20:9, 16:9 e 21:9 com foco pelo controle, a preparação dos shaders e o overlay; 60 fps na praia. A vibração do controle, o Adreno 5xx e as mudanças só da Mali não foram testados num aparelho de verdade aqui.

## Novidades da 0.5.12

Correções para desenhos faltando em GPUs mais lentas depois de pular a preparação dos shaders, para o caminho de memória que as GPUs Mali usam, e logs melhores para fechamentos com erro.

[Baixe o APK de preview v0.5.12](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.12).

- **Desenhos faltando depois de pular a preparação dos shaders** (#17): tocar em Jogar de novo durante a preparação deixava os shaders do jogo esperando no fim da fila dela, e uma GPU lenta desenhava a cena sem eles por minutos (o visual "metálico"). Agora os shaders que o jogo pede passam na frente; o resto continua no fundo.
- **O que a GPU escreve na memória do jogo, na Mali** (#2): voltava em blocos inteiros e podia desfazer o que o próprio jogo escreveu (um travamento na Mali no BOTWRecompAndroid). Agora só voltam as palavras que a GPU mudou.
- **Leitura dos arquivos do jogo, na Mali**: uma leitura que falhava no meio enquanto o app conferia aquela memória voltava em parte com zeros; agora ela é repetida (a partir do peanuts-native).
- **Logs**: uma exceção C++ não tratada ("no function at 0", #21) mostra qual foi e o código que a lançou; na Mali o log mostra os desenhos que usaram as cópias mais lentas (#2).

Validação: no POCO F7 Ultra, trocas de área a 30 fps; simulando o caminho de uma PowerVR com a preparação pulada, 40.688 desenhos pulados antes e 21.721 agora; o caminho da Mali deu a mesma imagem e o mesmo fps. Não testado numa Mali ou PowerVR de verdade aqui.

## Novidades da 0.5.11

Correções para GPUs Mali (iluminação, texturas) e para um fechamento com erro ao sair do app.

[Baixe o APK de preview v0.5.11](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.11).

- **Luz piscando em casas e masmorras na Mali** (#2): a lista das faixas de memória que a iluminação lê tinha espaço para 16, e uma masmorra precisa de 20 a 33; uma empurrava a outra para fora. Agora cabem 48, e uma faixa que volta a faltar passa para a frente.
- **Desenhos que gravam na memória do jogo, na Mali**: juntar duas faixas de memória encerrava a etapa de desenho no meio do desenho. Agora as faixas são juntadas antes de a etapa começar.
- **Texturas que a Mali não consegue suavizar**: lidas sem filtro (sem isso o resultado é indefinido: a grama ficava preta numa Mali-G68 no BOTWRecompAndroid). Pode ser a causa do contorno preto das flores (#14).
- **Fechamento com erro ao sair do app** (#2, #14): fechar deixava o driver da GPU se desmontar enquanto o app ainda desenhava ("FORTIFY: pthread_mutex_lock called on a destroyed mutex", ou um erro dentro do driver da Mali). Agora o app termina sem essa desmontagem.

Validação: no POCO F7 Ultra, fechar pelos apps recentes dava erro em 2 de 3 tentativas na 0.5.10 e em 0 de 6 agora; simulando o caminho da Mali, a rota da iluminação rodou sem erro, com a mesma imagem e o mesmo fps. Não testado numa Mali de verdade aqui.

## Novidades da 0.5.10

Um travamento na Mali corrigido: o jogo podia fechar sozinho, quase sempre perto de uma troca de área.

[Baixe o APK de preview v0.5.10](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.10).

- **Fechamento durante o jogo**: quando uma textura era apagada (muitas vezes numa troca de área), a thread que desenha podia usar o driver da GPU ao mesmo tempo, e o driver de uma Mali-G57 caía (#2). Agora a thread que desenha fica parada até a textura terminar de ser apagada.

Validação: no POCO F7 Ultra, a rota da issue #2 com o código nativo do jogo ligado e simulando o caminho da Mali, quatro trocas de área sem travar. Não testado numa Mali de verdade aqui.

## Novidades da 0.5.9

O brilho estourado na PowerVR e os idiomas chineses corrigidos; menos cópias pela CPU na Mali depois de carregar uma área.

[Baixe o APK de preview v0.5.9](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.9).

- **PowerVR**: a cena não fica mais branca - um formato de vértice que o driver não lê (as normais dos modelos) agora é desempacotado pelo shader (#8).
- **Chinês**: chinês simplificado e tradicional mostram os textos em chinês do jogo em vez dos em japonês (#12).
- **Mali, Xclipse e o driver da própria Qualcomm**: depois de carregar uma área, os desenhos não voltam mais a cópias completas pela CPU, e a memória de upload ociosa é devolvida (do BOTWRecompAndroid); render targets que o driver da Mali pode comprimir.
- **Correções**: um valor de 8 bits lido de uma textura é arredondado, não truncado; uma superfície da janela perdida na volta do segundo plano é criada de novo; um vídeo que não abre não derruba mais o jogo.

Validação: no POCO F7 Ultra, o caso da PowerVR reproduzido e corrigido, o texto em chinês conferido e a rota da issue #2 simulando o caminho da Mali. Não testado numa PowerVR ou Mali de verdade aqui.

## Novidades da 0.5.8

O jogo pode rodar sem compilar o código dele e sem copiar os dados; mais correções para as issues #2, #7 e #10.

[Baixe o APK de preview v0.5.8](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.8).

- **Código nativo do jogo (experimental)**: **Código do jogo: Nativo** (acima da pasta dos arquivos do jogo) roda o código ARM64 original do jogo direto no processador do celular, então a configuração não compila nada. Um jogo já instalado pode mudar em Vídeo > Código nativo do jogo. Desligado por padrão. Vem do BOTWRecompAndroid.
- **Arquivos do jogo usados no lugar**: **Arquivos do jogo: Usar no lugar** lê os dados do jogo direto da sua pasta (o romfs/ ou o romfs.bin dela), sem a cópia de ~6 GB. O Android pede acesso a todos os arquivos; a pasta tem que ficar onde está.
- **Um romfs.bin pronto** ao lado de exefs/ é aceito pela configuração: um arquivo em vez de ~3.800.
- **Correções**: voltar à tela inicial travava no Turnip com som tocando; o crash do rastreio de escrita da 0.5.7 e a coerência de memória na Mali (#2); até 16 imagens na swapchain (#10); compilação do código do jogo mais leve (#7); memória do jogo na GPU só com ~7 GB de RAM ou mais.

Validação: no POCO F7 Ultra, código nativo a 30 e 60 fps na vila, um reinício para a tela inicial e o caminho da Mali simulado; arquivos do jogo no lugar a partir de uma pasta romfs/ e de um romfs.bin. Não testado numa Mali de verdade aqui.

## Novidades da 0.5.7

Menos trabalho de CPU em celulares cujo driver não consegue mapear a memória do jogo na GPU (Mali, Samsung Xclipse, o driver da própria Qualcomm).

[Baixe o APK de prévia da v0.5.7](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.7).

- **Dados de vértices copiados só onde mudaram**: nesses drivers, todos os buffers de vértices e índices eram copiados a cada quadro (250 a 490 MB a cada 2 s numa Mali-G57). Agora o app percebe quais páginas da memória do jogo o jogo escreveu e copia só essas. Vem do BOTWRecompAndroid.
- **A versão do app** aparece no canto inferior direito da tela inicial.

Validação: no POCO F7 Ultra simulando o caminho de um driver como o da Mali, as cópias pela CPU no campo foram de 769 para 123 MB a cada 2 s, com a mesma imagem. Não testado numa Mali de verdade aqui.

Atualizar da v0.5.6 não recompila o código do jogo nem altera os saves.

## Novidades da 0.5.6

Correções do LAS Recomp original, duas correções do motor e uma verificação de arquivos do jogo danificados.

- **Nomes com acento**: um nome como "Sebastiã" era cortado no meio de uma letra e a seleção de arquivos travava; agora o nome é cortado em letras inteiras (8, como no console).
- **Arquivos do jogo danificados ou alterados**: a instalação confere cada arquivo do jogo por nome e tamanho; se algum estiver faltando, renomeado ou alterado, a tela inicial avisa (o jogo pode travar neles) e o log diz quais são.
- **Editor de saves**: o Dar item entrega o item escolhido (a partir da Escama de Sereia ele entregava outro).
- **Código do jogo compilado mais rápido** no celular (1.0.1: 284 s no POCO F7 Ultra, 416 s antes), e shaders que usam memória local pesam menos na GPU. Ao atualizar, o código do jogo de cada versão é compilado mais uma vez.

Validação: no POCO F7 Ultra, um arquivo novo com o nome "Sebastiã", 100 rupias dadas pelo editor de saves, o aviso de arquivos danificados na tela inicial e o código do jogo da 1.0.1 compilado em 284 s. Importar uma cópia realmente danificada não foi testado aqui (a verificação em si é testada com os arquivos reais da 1.0.0).

## Novidades da 0.5.5

Correções do que foi relatado na 0.5.4: a pescaria, o Auto caindo para 30 fps ao entrar numa área, a resolução dinâmica e as fontes personalizadas.

- **Pescaria**: a vista de baixo d'água mostrava outra sala, o lago antes do jogo começar, ou nada; os peixes voltaram, a 30 e a 60 fps e em qualquer proporção.
- **Taxa de quadros Auto**: os quadros gastos preparando os shaders de uma área nova não fazem mais ela cair para 30 fps por alguns segundos.
- **Resolução dinâmica** se guia pelo tempo da própria GPU, então o trabalho com shaders não a baixa mais.
- **Fontes personalizadas**: o app abre o próprio seletor de arquivos, onde dá para escolher arquivos de fonte.
- **LRZ do Turnip** ligado por padrão também nas Adreno 7xx; as barras laterais desfocadas ficaram mais leves (um terço das leituras de textura); os logs mostram o tempo da GPU por quadro.

Validação: no POCO F7 Ultra, a pescaria (baixo d'água preto na 0.5.4, os peixes de volta na 0.5.5), uma queda para 30 por execução em vez de duas com shaders novos, a resolução dinâmica estável numa área nova e uma fonte importada. LRZ numa Adreno 7xx e as barras laterais numa Mali não foram testados aqui.

## Novidades da 0.5.4

Mais partes do [LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus), do Nycolazs, incorporadas com o acordo do autor, e a correção de uma tela preta ao abrir.

- **Tela preta ao abrir** (0.5.3, relatada no X): uma janela que não abria fazia o app esperar até 10 minutos sem dizer por quê; agora o erro aparece depois de 5 s.
- **Erros de driver**: se o driver Vulkan falhar ao abrir, uma janela oferece instalar outro driver ou voltar ao do próprio celular.
- **Controles na tela**: botões com os ícones dos itens do próprio jogo, como opção (Configurações > Controles > Botões com os ícones dos itens); analógico fixo; só os botões que o jogo usa no momento (ligado por padrão).
- **Controles físicos**: o controle em uso é o que o jogo lê; botões de ação pelas letras, para controles estilo Xbox e portáteis.
- **Vídeo**: resolução interna de 1,25x e 1,5x; as faixas ao lado de uma imagem mais estreita mostram as bordas dela desfocadas (ou preto: Vídeo > Barras laterais).
- **Desempenho**: alvos de renderização comprimidos no Turnip (UBWC), menos cópias de cor, os níveis pequenos de brilho no próprio tamanho, e o código do jogo compilado no celular cerca de 6% mais rápido.
- **Menus em espanhol, francês, alemão, italiano e holandês** num celular configurado num desses idiomas.
- O jogo continua aberto enquanto você está na tela inicial do celular, e as configurações não se perdem mais quando o Android fecha o app.

Validação: no POCO F7 Ultra, a vila a 60 fps com o Turnip e a 30 fps com o driver da Qualcomm, o código do jogo da 1.0.1 compilado no celular, os ícones dos itens nos botões e a janela de erro do driver. Controles físicos, os novos idiomas e outras GPUs não foram testados aqui.

## Novidades da 0.5.3

Mais drivers abaixo do Vulkan 1.3, como os drivers Mali de fábrica de muitos celulares Samsung.

- **Mais cinco extensões ficaram opcionais** ([issue #2](https://github.com/mamcjr/LASRecompAndroid/issues/2), Galaxy A15 / Mali-G57): sem `synchronization2` o app usa as barreiras do Vulkan 1.0; sem o estado dinâmico estendido, os estados dos desenhos ficam embutidos nos pipelines (mais pipelines: mais engasgos na primeira vez nesses drivers); demote / terminate não são necessárias abaixo do Vulkan 1.3.

Validação: no POCO F7 Ultra com cada alternativa forçada, a vila desenha certo com o Turnip (60 fps) e com o driver da Qualcomm como Vulkan 1.1 (30 fps). Ainda não testado numa Mali de verdade.

## Novidades da 0.5.2

Drivers sem renderização dinâmica, como os drivers Mali de fábrica de muitos celulares Samsung.

- **Drivers sem `VK_KHR_dynamic_rendering`** ([issue #2](https://github.com/mamcjr/LASRecompAndroid/issues/2), Galaxy A15 / Mali-G57): o app não para mais na abertura; ele desenha com render passes clássicos (do BOTWRecompAndroid, que compartilha este renderizador).
- A mensagem de abertura lista todas as extensões que faltam, não só a primeira.

Validação: no POCO F7 Ultra com os render passes forçados, a vila, a geração de quadros, o SMAA e os menus desenham certo com o Turnip (60 fps) e com o driver da Qualcomm como Vulkan 1.1 (30 fps). Ainda não testado numa Mali de verdade.

## Novidades da 0.5.1

Turnip na Adreno 610 e em outras GPUs sem armazenamento de 16 bits.

- **GPUs sem armazenamento de 16 bits** ([issue #4](https://github.com/mamcjr/LASRecompAndroid/issues/4), Adreno 610 com Turnip): o app não para mais na abertura pedindo `storageBuffer16BitAccess`, que nenhum shader usa.
- **Confirmado numa Adreno 750** ([issue #3](https://github.com/mamcjr/LASRecompAndroid/issues/3)): com o Turnip e "Memória do jogo na GPU (Turnip)" ligada, textos e cores saem certos.

Validação: no POCO F7 Ultra com o armazenamento de 16 bits forçado a desligar, a vila desenha certo com o Turnip (60 fps) e com o driver da Qualcomm (30 fps). Ainda não testado numa Adreno 610 de verdade.

## Novidades da 0.5.0

Versões 1.0.1 e 1.1.0 do jogo, várias versões instaladas lado a lado, preparação de shaders e as correções do próximo beta do LAS Recomp original.

- **Versões 1.0.1 e 1.1.0 do jogo**, reconhecidas pelos próprios arquivos do jogo.
- **Várias versões instaladas:** Configurações > Saves e arquivos > **Adicionar outra versão**; o **JOGAR ‹ versão ›** da tela inicial alterna entre elas. Os saves são compartilhados; cada versão compila o próprio código do jogo uma vez. A versão base 1.0.0 fica enquanto houver outras instaladas.
- **Preparação de shaders** (do beta 5 original) na tela inicial: menos engasgos na primeira vez que uma área aparece.
- **Correções do beta 5 original:** saves tudo ou nada, a opção de amiibo do Dampe, um travamento de física e congelamentos, a emenda na iluminação dos interiores com a visão alargada, proporções mais largas, o lago do jogo da pesca.
- **Turnip nas Adreno 7xx** (alcance de 128 MB por shader, [issue #3](https://github.com/mamcjr/LASRecompAndroid/issues/3)): com "Memória do jogo na GPU (Turnip)" ligada, os shaders alcançam por ponteiro a memória do jogo acima desse alcance, então textos e cores saem certos. O Automático ainda usa as cópias nelas; ligue a opção para testar.
- Os 30 fps do Automático são 30 estáveis; drivers Vulkan 1.1 / 1.2 leem certo os recursos das extensões; pacotes de driver carregam a biblioteca do `meta.json`; abrir com a tela bloqueada espera em vez de parar.

Depois de atualizar, o código do jogo é compilado de novo uma vez.

Validação: no POCO F7 Ultra (Adreno 830, Turnip), 1.0.0, 1.0.1 e 1.1.0 instaladas juntas, alternadas pelas setas, as três até a vila; saves inalterados. Ainda não testado num celular de fato Vulkan 1.1 nem numa Adreno que não seja 8xx.

## Novidades da 0.4.1

Opções de compatibilidade do driver para GPUs em que o jogo desenha errado com o Turnip, e um arquivo de log para enviar com um relato de bug.

- **Compatibilidade do driver** (tela inicial: Configurações > Saves e arquivos), duas opções no **Automático** por padrão: os caminhos mais rápidos nas GPUs Adreno 8xx, onde foram feitos e testados, e os mais seguros nas outras. Cada uma também pode ser forçada a ligar ou desligar.
  - **Memória do jogo na GPU (Turnip):** a memória do jogo mapeada direto na da GPU, ou copiada a cada quadro (custa CPU, mas desenha certo onde o jeito rápido falha).
  - **Z de baixa resolução do Turnip (LRZ):** desligado, define `TU_DEBUG=nolrz` antes de o driver carregar, como faz o [LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus). Vale depois de reiniciar.
- **Salvar arquivo de log:** `lasrecomp-log.txt` numa pasta escolhida pelo seletor do Android (gerenciadores de arquivos não alcançam a pasta do próprio app); depois de um travamento, a execução anterior fica no `lasrecomp-log-previous.txt`. O log também passou a mostrar o alcance dos storage buffers e os tipos de memória da GPU.

Validação: no POCO F7 Ultra (Adreno 830, Turnip), o Automático mantém os dois caminhos rápidos (60 fps na vila, como na 0.4.0); com os dois desligados, a vila desenha certo pelas cópias (30 fps estáveis; 48–60 a 60 fps). Pasta do log escolhida, gravada e rotacionada no celular. Ainda não testado numa Adreno que não seja 8xx, o caso para o qual o Automático existe ([issue #3](https://github.com/mamcjr/LASRecompAndroid/issues/3), uma Adreno 750).

## Novidades da 0.4.0

Geração de quadros (30 → 60 e 60 → 120), mods do jogo, menus em português e um novo upscaler.

- **Geração de quadros** (Vídeo > Geração de quadros, desligada por padrão): quadros intermediários feitos a partir da imagem, da profundidade da cena e do movimento da câmera, adaptados do [LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus). Os 30 fps do jogo viram 60 e, com a opção 120 Hz, os 60 viram 120 (o jogo continua no próprio relógio de 60 Hz). O HUD fica no lugar e o Link não treme; quando a GPU não dá conta, a geração pausa sozinha e tenta de novo depois. No POCO F7 Ultra com Turnip, a 60 → 120 na vila, custou ~0,4 ms de GPU por quadro real e ficou ligada o tempo todo. Com o driver padrão da Qualcomm, prefira 30 fps.
- **Opção 120 Hz** (abaixo da geração, desligada por padrão): ligada, pede o modo mais rápido da tela e os 60 fps viram 120; desligada, pede 60 Hz. Quando o próprio celular fixa a tela em 120 Hz nas configurações, os intermediários acompanham a tela.
- **Movimento dos objetos** (experimental): personagens que se movem sozinhos também andam nos quadros intermediários.
- **Mods** (Configurações > Mods): pastas com `romfs` dentro, como no Eden e no Ryujinx, cada uma ligada ou desligada; a pasta pode ser importada pelo seletor do Android. Nenhum mod vem com o app.
- **Menus em português** quando o celular está em português: configurações, tela inicial, editor de save e mensagens.
- **Upscaler Snapdragon Game Super Resolution 1** (Qualcomm): uma passada só, mais leve que o FSR 1.
- **Overlay de desempenho:** FPS com a geração (FPS+FG), estilo resumido em uma linha (FPS, FPS+FG, RAM, temperatura da bateria) e arrastável para qualquer lugar da tela.
- **Menu com controle:** o primeiro aperto não se perde, esquerda/direita mudam valores, A ou L/R entram na página e B fecha.
- **Drivers Vulkan 1.1 / 1.2** com as extensões equivalentes ao 1.3 agora são aceitos (como drivers Mali de fábrica); se faltar alguma, a mensagem diz qual.
- **Shaders com cálculo de 32 bits** (Vídeo): para drivers que desenham iluminação, grama ou textos errados.
- **A configuração ocupa menos espaço:** o `romfs.bin` é montado direto da pasta escolhida. O espaço livre pedido caiu de ~14 GiB para ~8 GiB, e instalações existentes liberam ~5,7 GiB sozinhas.
- **Compilação da configuração:** funções do jogo fora dos perfis de jogo (lista do LASRecomp-Android-Plus) são compiladas sem otimização.
- **Resolução Dinâmica com 30 fps fixos** mira o orçamento de 30, não o de 60.
- Visual do menu e dos controles na tela no estilo do Link's Awakening. Sem randomizer no Android.

Validação: no POCO F7 Ultra, geração de quadros 30 → 60, 60 → 120 e 30 → 120 com Turnip e com o driver padrão; mods (aplicar, desligar, importar pelo seletor); menus traduzidos; menu com controle simulado; overlay arrastado; SGSR 1; a configuração do jogo do zero a partir da pasta escolhida (~7 min 40 s: o `romfs.bin` em ~45 s, depois a compilação), e o jogo rodou com um mod ligado até a vila. Ainda não testados num celular: drivers Vulkan 1.1 (Mali) e a Adreno 750.

## Novidades da 0.3.9

Foco em compatibilidade com mais celulares e drivers.

- **Driver padrão sem `shaderInt64`** (ex.: Galaxy S23, Adreno 740): o cálculo de endereços e carry dos shaders passa a usar palavras de 32 bits quando o driver não tem inteiros de 64 bits. No S23 com o driver Qualcomm, voltaram a iluminação, as touceiras de grama e os textos do inventário. Drivers com o recurso, como o Turnip, continuam no caminho nativo. [Diagnóstico](docs/ANDROID-S23-STOCK-RENDERING.md).
- **Inicialização Vulkan mais robusta:** a swapchain só pede usos e composição que a superfície suporta; o cache de pipelines é validado antes do uso; recursos opcionais são consultados antes de serem habilitados. Quando algo falha, a mensagem de erro mostra o motivo na tela, sem precisar de adb.
- **Importação:** confere o espaço livre antes de copiar, detecta cópias incompletas e recusa a pasta que o próprio app já importou.
- **30 FPS fixo agora segura em 30 no Turnip.** O jogo escolhe seu modo pelo número de vsyncs que cada frame realmente dura, e com o render thread os frames no Turnip cabiam em um só, então ele voltava para 60. Agora a opção ativa o modo de 30 FPS do próprio jogo e a apresentação espera os dois vsyncs, como no Switch. No POCO F7 Ultra: 30,0 FPS estáveis com Turnip e com o driver padrão, voltando ao normal ao trocar para Auto. O modo Auto não mudou.
- **Novas instalações** começam em 30 FPS fixos e 50% de resolução interna. Configurações já salvas continuam valendo.
- **Formulário de bug** pergunta em qual etapa a falha acontece, e uma captura da mensagem de erro já ajuda.
- **Ferramentas de medição** (rota de benchmark na vila, matriz de configurações, traces de tempo de GPU e texturas), todas desligadas por padrão.

Validação: no Galaxy S23 com o driver padrão, iluminação, grama e textos conferidos visualmente em duas cargas, com o APK anterior como controle. No PC, testes do tradutor de shaders em 32 bits, do cache de shaders, das tabelas de constantes e da inicialização Vulkan. GPUs Mali ainda precisam de teste em aparelho real. [Compatibilidade](docs/ANDROID-COMPATIBILITY.md).

## Novidades da 0.3.8

APK 0.3.8 atualizado: a tela inicial mostra apenas **PLAY**, sem o seletor Vanilla/seed. O novo fundo segue o visual de vila em miniatura do jogo, com um pequeno Android aventureiro.

![Ícone Android aventureiro](docs/icon/android-hero.png)

![Novo fundo da ilha com Android](docs/artwork/android-island.png)

- **Menu touch:** categorias laterais, descrições junto das opções, controles maiores, seletores e rolagem por arraste, com botão fixo para voltar.
- **Otimizações:** reaproveitamento de pipelines, buffers de conversão de texturas e cópias de leitura na arena; comparação exata para texturas estáveis e tradução de shaders compute em fila. Compiladores de shaders configuráveis.
- **ADPF estável:** mantém a medição anterior por tempo decorrido e a sessão sincronizada. No teste do usuário a 50% com Turnip, os intervalos capturados melhoraram de cerca de 52-58 FPS para 58,9-59,9 FPS. Ainda há picos isolados; não é benchmark controlado nem garantia para outros aparelhos.
- **Inicialização após atualização:** ferramentas internas só são extraídas quando o conteúdo muda.
- **Artes novas:** ícone Android aventureiro e fundo original de ilha gerados com OpenAI. São ilustrações de fã, não assets extraídos do jogo.

Validação: build de release no PC, 22 verificações dos caches, 12 verificações simuladas de gestos e 28 testes de transferência de saves. O usuário testou o frametime no aparelho com Turnip. O caminho Qualcomm/Mali e todos os fluxos do menu ainda precisam de validação mais ampla. [Otimizações](docs/ANDROID-OPTIMIZATIONS.md) · [Menu touch](docs/ANDROID-TOUCH-SETTINGS.md).

<!-- stationary-matrix-s23:start -->
## Desempenho medido — Galaxy S23

21/10/2026 · SM-S911B, Adreno 740, Android 16 · **FPS em Auto**. Cena parada em Mabe Village, mesma posição/save, uma execução com Turnip e todas as 40 combinações. Cada perfil teve 10 s de acomodação e 30 s de coleta. Os valores são FPS médios de apresentação medidos pelo Android. Auto permite ao jogo escolher 30/60 FPS; não desbloqueia 120 FPS.

**Condição de teste:** APK local de diagnóstico, Turnip v26.0.0 R8, ADPF preservado e `LARECOMP_VK_NO_PLACED=1` com Turnip. Sem esse contorno temporário de memória, o Turnip encerrou por falta de memória neste S23, inclusive após fechar outros apps. Esses números não representam uma correção já publicada na release 0.3.8.

<details>
<summary>FPS com Turnip — 40 amostras</summary>

| Resolução | Aspecto | Filtro | AA | Turnip R8 |
| --- | --- | --- | --- | ---: |
| 50% | 16:9 | Bilinear | Desligado | 31,28 |
| 50% | 16:9 | Bilinear | SMAA | 30,37 |
| 50% | 16:9 | FSR1 | Desligado | 31,14 |
| 50% | 16:9 | FSR1 | SMAA | 32,28 |
| 50% | Unlocked | Bilinear | Desligado | 29,92 |
| 50% | Unlocked | Bilinear | SMAA | 29,81 |
| 50% | Unlocked | FSR1 | Desligado | 29,30 |
| 50% | Unlocked | FSR1 | SMAA | 27,24 |
| 75% | 16:9 | Bilinear | Desligado | 29,97 |
| 75% | 16:9 | Bilinear | SMAA | 30,00 |
| 75% | 16:9 | FSR1 | Desligado | 29,91 |
| 75% | 16:9 | FSR1 | SMAA | 29,68 |
| 75% | Unlocked | Bilinear | Desligado | 26,32 |
| 75% | Unlocked | Bilinear | SMAA | 24,26 |
| 75% | Unlocked | FSR1 | Desligado | 23,27 |
| 75% | Unlocked | FSR1 | SMAA | 22,61 |
| 1x | 16:9 | Bilinear | Desligado | 25,21 |
| 1x | 16:9 | Bilinear | SMAA | 23,75 |
| 1x | 16:9 | FSR1 | Desligado | 25,31 |
| 1x | 16:9 | FSR1 | SMAA | 23,33 |
| 1x | Unlocked | Bilinear | Desligado | 20,59 |
| 1x | Unlocked | Bilinear | SMAA | 20,05 |
| 1x | Unlocked | FSR1 | Desligado | 20,16 |
| 1x | Unlocked | FSR1 | SMAA | 21,50 |
| Dynamic | 16:9 | Bilinear | Desligado | 29,93 |
| Dynamic | 16:9 | Bilinear | SMAA | 29,97 |
| Dynamic | 16:9 | FSR1 | Desligado | 30,00 |
| Dynamic | 16:9 | FSR1 | SMAA | 29,97 |
| Dynamic | Unlocked | Bilinear | Desligado | 29,96 |
| Dynamic | Unlocked | Bilinear | SMAA | 29,96 |
| Dynamic | Unlocked | FSR1 | Desligado | 29,55 |
| Dynamic | Unlocked | FSR1 | SMAA | 28,30 |
| Match Display | 16:9 | Bilinear | Desligado | 24,96 |
| Match Display | 16:9 | Bilinear | SMAA | 23,74 |
| Match Display | 16:9 | FSR1 | Desligado | 26,95 |
| Match Display | 16:9 | FSR1 | SMAA | 24,77 |
| Match Display | Unlocked | Bilinear | Desligado | 21,05 |
| Match Display | Unlocked | Bilinear | SMAA | 20,68 |
| Match Display | Unlocked | FSR1 | Desligado | 20,46 |
| Match Display | Unlocked | FSR1 | SMAA | 20,25 |

</details>

Sem FSR1 = bilinear; AA ligado = SMAA. Dynamic varia a resolução durante a amostra. O teste é uma exploração por configuração, com uma amostra por combinação; não demonstra estabilidade em movimento nem ganho causal de uma opção isolada. Ordem, temperatura e caches podem influenciar os resultados. [Protocolo e telemetria](docs/ANDROID-STATIONARY-MATRIX.md) · [Dados de FPS](docs/benchmarks/galaxy-s23-20261021.json).

Driver padrão: comparação interrompida por renderização incompleta (iluminação, grama e textos relatados). Seus números parciais foram excluídos desta tabela. A causa (falta de `shaderInt64`) foi corrigida na 0.3.9; a medição com o driver padrão ainda não foi refeita. O teste do POCO F7 Ultra fica para depois da investigação de compatibilidade.
<!-- stationary-matrix-s23:end -->

## Importar e exportar saves

Na tela inicial, abra **Settings → Saves & files → Saves - Eden / Yuzu / Ryujinx**:

- **Import save folder**: selecione a pasta de saves de *Link's Awakening*, que contém `savedata0.bin`
  (ou outro `savedataN.bin`) e os demais arquivos `.bin` do jogo.
- **Import save ZIP**: selecione um ZIP dessa pasta. Uma pasta externa dentro do ZIP é aceita; arquivos com
  saves de mais de um perfil são recusados para evitar misturar progressos.
- **Export saves**: escolha onde salvar o ZIP. Com o jogo fechado no emulador, extraia o conteúdo na pasta
  de saves de *Link's Awakening* aberta pelo próprio Eden, Yuzu ou Ryujinx.
- **Export previous saves**: exporte o backup anterior à última importação. Para restaurá-lo, importe esse ZIP.

A importação substitui todos os slots do conjunto selecionado e mantém uma cópia dos saves anteriores. A
transferência funciona antes de iniciar o jogo. Se o Android não permitir selecionar a pasta de outro app,
exporte os saves pelo emulador para uma pasta acessível, como Documentos, e selecione essa cópia ou ZIP.
São transferidos os arquivos originais `.bin`, sem conversão; dados extras do randomizer não fazem parte do ZIP.

## Capturas de tela

![A tela inicial](docs/android/start_screen.jpg)

| ![Mapa aberto, 58 fps](docs/android/overworld.jpg) | ![Praia de Toronbo Shores, 60 fps](docs/android/beach.jpg) |
|:-:|:-:|
| ![Encontrando a espada](docs/android/sword.jpg) | ![Toronbo Shores](docs/android/shore.jpg) |

Em um POCO F7 Ultra com Turnip: os controles de toque na tela e o overlay de desempenho ligado (canto superior esquerdo).

![Vila Mabe em 75% (1080p), tela cheia, 60 fps](docs/android/1080p_fullscreen.jpg)

Em 75% de resolução interna (1080p) e em tela cheia: 55-60 fps, quase sempre 60.

![Vila Mabe em 75% (1080p), 16:9, 60 fps](docs/android/1080p_16x9.jpg)

Em 75% (1080p) em 16:9, o formato do Switch (barras nas laterais): 60 fps estáveis.

![Vila Mabe na resolução nativa, tela cheia, 30 fps](docs/android/native_fullscreen.jpg)

Na resolução nativa (3200×1440, 100%) e em tela cheia: 30 fps estáveis, no modo de 30 fps do próprio jogo (velocidade
normal).

## Estado atual

Testado em um **POCO F7 Ultra** (Snapdragon 8 Elite / Adreno 830, Android 16) com o driver **Turnip Gen8 V37**:

- o jogo inicia, os vídeos tocam com som, e os menus, os saves e a jogabilidade funcionam;
- **60 fps estáveis**, inclusive no mapa aberto, na resolução interna padrão de 50% (720p): 98% do tempo a 60 nas
  nossas medições no mapa aberto, sem nenhum quadro acima de 18 ms. Em 75% (1080p) segurou 60 em 16:9 e rodou a
  55-60 fps em tela cheia nos nossos testes, e na resolução nativa (3200×1440) em tela cheia a 30 estáveis. O jogo ainda tem o seu próprio modo de 30 fps, como no Switch, para quando um quadro não cabe;
- **controles de toque**: um analógico flutuante, A / B / X / Y, L / R / ZL / ZR, Menos / Mais e um botão de menu,
  exibidos enquanto nenhum controle está conectado (somem assim que um é conectado). O layout pode ser editado
  (arrastar para onde quiser, tamanho, opacidade) na aba Controls do menu do jogo; o botão voltar do Android abre o
  menu;
- controles Bluetooth (testado com um GameSir X4 Aileron), com botões remapeáveis na aba Controls;
- uma opção de taxa de quadros (aba Video): Auto (a escolha de 30 / 60 do próprio jogo), 30 fps ou 60 fps;
- um overlay de desempenho (fps, tempo de quadro, frequência e uso de CPU, diagnóstico do ADPF e núcleos por thread, GPU, memória, temperatura, bateria), e sem tela preta quando o app
  volta do segundo plano. O menu do jogo deixa de fora as opções do desktop (tela cheia, 4K / 8K, randomizer).

### O que deixou rápido

Os shaders do jogo são traduzidos do código da GPU do Switch para GLSL em tempo de execução. No Adreno os shaders
traduzidos eram o gargalo, então no Android o tradutor agora:

- resolve as pilhas de controle de fluxo na tradução, em vez de mantê-las como arrays em cada shader;
- transforma desvios, laços e tabelas de salto (lidas das constantes do próprio shader) em código estruturado
  `if` / `for` / `switch`, em vez de uma máquina de estados `switch (pc)`, que o compilador mobile lidava mal (o
  shader de iluminação do mapa aberto foi de 24 para 16-19 registradores e de 2884 para 1717 instruções);
- converte valores de meia precisão com as instruções da própria GPU nos shaders de fragmento e de compute.

No lado da CPU:

- **uma thread de renderização**: as listas de comandos do jogo são traduzidas para Vulkan numa thread própria
  enquanto o jogo trabalha no quadro seguinte, e entregues à GPU em partes, para ela começar antes de o quadro inteiro
  estar traduzido. A thread do jogo passou de ~11,4 para ~7,4 ms de trabalho por quadro;
- **o núcleo 0 do Switch, emulado**: o jogo roda algumas das suas threads de tarefas no mesmo núcleo da thread
  principal, onde elas se revezam; em paralelo de verdade, uma thread principal mais rápida expunha uma condição de
  corrida no sistema de tarefas (um crash). Agora essas threads se revezam aqui também, e os outros núcleos do jogo
  seguem em paralelo;
- **controle de ritmo de quadros** que distingue os quadros de 30 fps do próprio jogo de um quadro de 60 fps que
  atrasou, dicas de desempenho do Android (ADPF) com sessão unificada para as duas threads mirando 60 fps, e correções de três condições de
  corrida de sincronização no kernel emulado;
- o runtime é compilado com otimização, os fences de GPU do jogo não esperam mais o compositor, e o trabalho por draw
  é guardado em cache.
- nos drivers que usam o caminho de cópias, os dados de vértices e índices são copiados apenas das páginas alteradas
  pelo jogo (v0.5.7). O volume de cópias pela CPU caiu numa simulação do caminho Mali; ainda não foi medido ganho de
  FPS em aparelhos reais com Mali, Xclipse ou o driver padrão da Qualcomm.

## Turnip ou o driver do próprio celular

O jogo roda, **com a iluminação**, tanto com o driver **Turnip** do Mesa quanto com o driver **Qualcomm** do próprio
celular. O Turnip continua sendo o indicado para **60 fps**:

| Driver | Iluminação | Mapa aberto (720p) |
|---|---|---|
| Turnip | sim | 60 fps (98% do tempo) |
| Qualcomm do celular | sim | 30 fps |

![Vila Mabe no driver Qualcomm do próprio celular, com a iluminação, 30 fps](docs/android/qualcomm_driver.jpg)

No driver Qualcomm do próprio celular, sem o Turnip (a linha da GPU no overlay diz "Qualcomm"): a iluminação está lá.

Os shaders do jogo leem e escrevem diretamente na memória do jogo, nos mesmos endereços que a CPU usa: por exemplo, a
lista de luzes de cada quadro é montada por um compute shader e depois lida pelos shaders de pixel, e alguns shaders
chegam aos dados por ponteiros. No PC, a memória do jogo é importada para a GPU com `VK_EXT_external_memory_host`,
que nenhum dos dois drivers tem.

- O **Turnip** tem `VK_EXT_map_memory_placed`: a memória da GPU é alocada exatamente no endereço do heap do jogo,
  então CPU e GPU compartilham a mesma memória, sem cópias.
- **Qualquer outro driver** (o da Qualcomm e, em princípio, Mali, Xclipse e outros) passa por uma **arena na GPU**:
  as regiões de memória que os shaders escrevem ficam na GPU, então os draws que as leem veem os resultados no mesmo
  quadro; as mudanças da CPU são detectadas e copiadas pela GPU, e os resultados da GPU voltam para a memória do jogo
  quando ela termina. As regiões que os shaders alcançam por ponteiros são descobertas durante o jogo: os shaders
  registram as leituras fora das regiões conhecidas e elas são adicionadas. Isso custa mais que a memória
  compartilhada do Turnip, daí os 30 fps por enquanto.

## Limitações atuais

- Testado em Snapdragon (Adreno): com o Turnip a 60 fps, com o driver do próprio celular a 30 fps (com a iluminação
  nos dois). O app carrega o Turnip com [libadrenotools](https://github.com/bylaws/libadrenotools); o driver não está
  incluído, você fornece o seu. **Mali**: o jogo rodou em uma Mali-G615 a 20-30 fps; desde a 0.3.3 as texturas são
  decodificadas na CPU (a Mali não tem texturas BC, o formato do Switch), o que corrige os blocos coloridos vistos
  nela - ainda a confirmar em mais celulares Mali. Xclipse e outras devem funcionar pelo mesmo caminho: relatos são
  bem-vindos.
- Você precisa dos seus próprios arquivos extraídos do jogo v1.0.0, v1.0.1 ou v1.1.0. A configuração confere o espaço
  livre adicional necessário para os seus arquivos (cerca de **8 GiB** com o dump testado; reservar 12 GB deixa uma
  margem): copia o ExeFS e monta a imagem de dados do RomFS direto da pasta selecionada. Você pode apagar o dump
  original do celular após a configuração terminar, se tiver um backup.
- A primeira configuração compila o código do jogo no celular. Uma configuração completa levou cerca de 7 min 40 s
  no POCO F7 Ultra na v0.4.0; na v0.5.6, só a compilação do código do jogo v1.0.1 levou 284 s no mesmo aparelho.
  O tempo varia conforme o celular e a versão do jogo.
- Mudar a resolução com o jogo rodando pode fechar o app. Mude na tela de título.
- Ainda sem randomizer no celular.

## Instalação

Você precisa de um celular arm64 com Android 11 ou mais novo (testado num Snapdragon), dos seus próprios arquivos
extraídos (v1.0.0, v1.0.1 ou v1.1.0: as pastas `exefs` e `romfs`) copiados em alguma pasta do celular e, para 60 fps numa GPU Adreno,
de um pacote do driver Turnip (o `.zip` do adrenotools, o mesmo usado por outros emuladores).

1. Instale o APK da página de [Releases](https://github.com/mamcjr/LASRecompAndroid/releases).
2. Abra o app, toque em **Game files folder** e escolha a pasta que contém `exefs` e `romfs` (ou a pasta acima dela).
   O Android pede permissão de acesso a ela: o app copia o ExeFS e monta uma imagem de dados do RomFS na própria pasta.
3. Aguarde a configuração: a cópia, a imagem de dados do jogo e o código do jogo (mantenha a tela ligada). A primeira
   execução demora mais; as seguintes reutilizam o código compilado, salvo quando uma atualização exigir recompilação.
4. Opcional, para 60 fps em Adreno: **Settings > Prelaunch > Vulkan driver > Choose driver**, escolha o `.zip` do
   Turnip e depois **Restart now**. Sem isso o jogo roda no driver do próprio celular, com a iluminação, a 30 fps.
   Se um driver deixar a tela embaralhada ou o app não abrir, segure o ícone do app e escolha
   **Driver do sistema**: o app volta para o driver do próprio celular. Testados no Adreno 830 (Snapdragon 8 Elite):

   | Driver | Resultado |
   | --- | --- |
   | Turnip Gen8 V37 | funciona, 60 fps |
   | [whitebelyash](https://github.com/whitebelyash/freedreno_turnip-CI/releases) Stable Turnip V2, Mainline Turnip V32, A8XX Turnip V29 | funcionam, 60 fps |
   | Turnip v26.3.0-R6 | tela embaralhada, depois fecha no jogo |
   | [K11MCH1](https://github.com/K11MCH1/AdrenoToolsDrivers/releases) Turnip A8XX Draft (`turnip_a8xx.zip`) | a GPU para de responder (device lost) |
   | K11MCH1 Turnip v26.0.0 R8 | feito para A7xx: sem GPU aqui, então o app usa o driver do próprio celular |
5. **Play**, com os controles de toque ou um controle. O botão de menu na tela, o botão voltar ou Menos + Mais no
   controle abrem o menu do jogo.

O app guarda tudo em `Android/data/com.lasrecomp.android/files/`: saves, configurações, o cache de pipelines e os
arquivos do jogo. Desinstalar o app apaga essa pasta, inclusive os saves: copie a pasta `save` para fora antes.

## Compilando a partir do código

No Windows com Git Bash, o Android SDK com **NDK 30.0.16248370** e **CMake 3.30.4**, um celular com depuração USB e
Python 3.12. No Linux os mesmos passos devem funcionar com bash, mas não foram testados.

1. As dependências do app (SDL3, shaderc, Vulkan-Headers, VMA, volk e a fonte DejaVu):
   `bash android/deps/build_deps.sh`.
2. Opcional: FFmpeg, para os vídeos e o fundo da tela inicial. O `configure` dele exige um shell Unix, então no
   Windows rode no WSL: `wsl -- bash android/deps/build_ffmpeg.sh`.
3. O compilador do código do jogo que o app carrega (Python 3.14 para Android, capstone, lz4, zig):
   `bash android/deps/build_gen_deps.sh`; o unicorn também exige um shell Unix:
   `wsl -- bash android/deps/build_unicorn.sh`.
4. O app: `cd android/lasrecomp && ./gradlew assembleRelease` (assinado com a sua chave de
   `~/.lasrecomp/keystore.properties` se ela existir, senão com a chave de debug), depois
   `adb install -r app/build/outputs/apk/release/app-release.apk`, e configure como em [Instalação](#instalação).

Para desenvolvimento, o código do jogo ainda pode ser compilado no PC e enviado:
`bash android/build_gamelib.sh <dump>/exefs` (com `python -m venv tools/venv` e `pip install lz4 capstone unicorn`),
depois `bash android/push_game.sh <pasta com exefs/ e romfs/>`.

## Créditos

- **[LAS Recomp](https://github.com/peiikai/LASRecomp)**, de peiikai: o recompilador, o runtime, o renderizador Vulkan
  e o tradutor de shaders sobre os quais este port foi feito. O README dele dá os créditos a todos os envolvidos,
  incluindo o LAS-Randomizer e os mods da comunidade que as opções dele reimplementam.
- **[LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus)**, de Nycolazs (MIT): o caminho de
  Vulkan 1.1 / 1.2 com extensões para drivers abaixo do 1.3 (`runtime/nvn/vulkan/device.c`) segue a abordagem dele, e
  a lista de funções quentes do jogo, tirada de perfis de jogo (`tools/hot_functions.txt`), permite à configuração
  compilar o resto mais rápido; a geração de quadros por reprojeção (`runtime/nvn/vulkan/framegen.c`) é adaptada
  da dele. Com o acordo do autor, mais partes dele foram incorporadas a este projeto: o diálogo de erro do driver, a
  escolha do controle, a gravação segura das configurações, o serviço que mantém o jogo vivo, o analógico fixo e os
  botões de toque conforme o contexto, os botões de ação pelas letras, os botões com
  os ícones dos itens, 1,25x / 1,5x, as barras laterais desfocadas,
  os alvos de renderização comprimidos do Turnip (UBWC), os níveis pequenos de brilho no próprio tamanho, as cópias
  de cor sob demanda, a importação do heap desligada nos celulares, a ordem dos arquivos na compilação e os textos
  dos menus em espanhol, francês, alemão, italiano e holandês (que vêm do
  [deedywu/LASRecomp](https://github.com/deedywu/LASRecomp), MIT).
- [SDL 3](https://libsdl.org) (zlib): janela, entrada, áudio e a activity do Android.
- [libadrenotools](https://github.com/bylaws/libadrenotools), de bylaws (BSD 2-Clause): carrega um driver Vulkan
  personalizado.
- [Mesa Turnip](https://docs.mesa3d.org/drivers/freedreno.html) (MIT): o driver Vulkan para o qual o app foi feito
  (não incluído).
- [shaderc](https://github.com/google/shaderc) (Apache 2.0), [Vulkan-Headers](https://github.com/KhronosGroup/Vulkan-Headers)
  (Apache 2.0 / MIT), [volk](https://github.com/zeux/volk) (MIT) e
  [Vulkan Memory Allocator](https://github.com/GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator) (MIT).
- [FFmpeg](https://ffmpeg.org) (LGPL 2.1+, opcional, ligado dinamicamente): reprodução dos vídeos.
- O compilador do código do jogo, executado no celular: [Python](https://www.python.org) 3.14 (licença PSF),
  [Zig](https://ziglang.org) 0.17 (MIT), [Capstone](https://github.com/capstone-engine/capstone) 5.0.9 (BSD 3-Clause),
  [Unicorn](https://github.com/unicorn-engine/unicorn) 2.1.4 (GPL 2.0; o código-fonte sem modificações:
  [2.1.4](https://github.com/unicorn-engine/unicorn/archive/refs/tags/2.1.4.tar.gz), compilado por
  `android/deps/build_unicorn.sh`) e [LZ4](https://github.com/lz4/lz4) 1.10.0 (BSD 2-Clause).
- [Dear ImGui](https://github.com/ocornut/imgui) (MIT): o menu sobreposto e a tela inicial.
- [SMAA](https://github.com/iryoku/smaa) e [AMD FidelityFX Super Resolution 1](https://github.com/GPUOpen-Effects/FidelityFX-FSR)
  (MIT): as opções de anti-aliasing e de upscaler, embutidas no renderizador.
- [Snapdragon Game Super Resolution 1](https://github.com/SnapdragonStudios/snapdragon-gsr), da Qualcomm (BSD 3-Clause,
  [`third_party/sgsr/LICENSE`](third_party/sgsr/LICENSE)): a opção de upscaler Snapdragon GSR 1
  (`runtime/nvn/vulkan/shaders.c`).
- Mods do jogo (Configurações > Mods, `runtime/mods.c`): pastas com uma pasta `romfs` dentro, como no Eden ou no
  Ryujinx, cada uma ligada ou desligada no menu; nenhum vem com o app. Importe a pasta de um mod em Configurações >
  Mods > Importar pasta de mod (ou copie-a para `Android/data/com.lasrecomp.android/files/mods/`).
- O robô do Android na tela inicial é reproduzido ou modificado a partir de trabalho criado e compartilhado pelo
  Google e usado de acordo com os termos da [Licença Creative Commons Atribuição 3.0](https://creativecommons.org/licenses/by/3.0/).
- [Fontes DejaVu](https://dejavu-fonts.github.io) (licença Bitstream Vera): substituta da fonte de sistema do Switch.

## Aviso legal

Este é um projeto de fã. Não tem afiliação, endosso nem patrocínio da Nintendo. *The Legend of Zelda* e *Link's
Awakening* são marcas registradas da Nintendo. Nenhum arquivo, código, recurso ou fonte do jogo está incluído, neste
repositório ou em qualquer build. Você precisa fornecer a sua própria cópia, obtida legalmente, dos arquivos do jogo
para jogar.

## Contribuições

Relate problemas e sugestões do Android nas [Issues deste fork](https://github.com/mamcjr/LASRecompAndroid/issues).
Português e inglês são bem-vindos. Consulte [CONTRIBUTING.md](CONTRIBUTING.md) para saber quais informações do
aparelho incluir, como desenvolver para Android e como validar e enviar alterações.

## Licença

O código é aberto sob a [Licença MIT](LICENSE). O aviso original de copyright de Peiikai foi preservado;
um aviso adicional identifica as contribuições de mamcjr e dos colaboradores do LASRecompAndroid.
Os componentes de terceiros mantêm as suas próprias licenças (acima, e no
[README original](https://github.com/peiikai/LASRecomp#license)). A licença cobre
apenas o código deste projeto: ela não concede nada sobre o jogo da Nintendo, que você mesmo precisa fornecer.
