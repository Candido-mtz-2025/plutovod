# RX58 — candidato de estabilizacao

Base RX57: modo 35 29.05 FPS, modo 36 28.62 FPS em 38 amostras horizontais apos recuperacao; modo 36 teve queda anterior a ~8 FPS, 193 descartes catchup acumulados. Swap ativo sem uso no momento das leituras. Nao ha prova de ganho por swap. Apenas sete amostras de A/V validas no modo 36.

- Catchup avançado GPU 30 FPS: apos 3 quadros com atraso >200 ms, cap 20 FPS se abaixo de 350 ms; original 8 FPS em atraso >=350 ms ou apos 30 quadros consecutivos >200 ms, ou perda do caminho GPU. Cap 8 fica latched ate seis quadros saudaveis (regra anterior <80 ms ou timestamp invalido). Perfis comuns mantem cap 8. Todos os quadros de referencia continuam decodificados. Reinicia credito ao mudar cap. Diagnosticos catchupCap e catchupEscalations.
- Auto som opt-in agora funciona nos modos intermediarios, apenas com 12 amostras consecutivas validas/estaveis, 8 ruins e ultima ruim, A/V <= -250 ms, feed-av >=350 ms, >=24 FPS, sem catchup, trafego de audio e cooldown de 30s. Uma reparacao por inicio do receptor. Nao repara relogio invalido nem silencio. Full HD 20 permanece excluido. Nao modifica codec ou tamanho de buffer.
- avInvalidReason: 0 valido, 1 fila nao iniciada, 2 geracao diferente, 3 relogio falhou/descontinuidade, 4 amostra invalida, 5 mapa ausente/ambiguo, 6 video antigo/ausente, 7 diferenca fora da faixa.
- Mantem RX57 apresentacao, limites de resolucao, glFinish e lifetime do IOSurface, fila pendente unica, perfis, PIN, crop/zoom, log limitado. Nao ativa swap no boot. Sem Full HD 30 novo.
- Validacao fisica pendente: modo 35 e 36 com som, inicio, 5 min continuo, rotacao, sair/voltar, reconectar e verificar ausencia de falhas; se modo36 instavel usar modo35. RX57 preservada para rollback. Nao declarar release final ate teste.
