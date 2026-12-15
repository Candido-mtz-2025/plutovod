# RX55 — Perfis BGRA organizados

| ID | Solicitado | FPS | Estado |
|---|---|---|---|
| 0 | 854x480 | 30 | fallback seguro |
| 1 | 1280x720 | 30 | HD |
| 32 | 1440x810 | 30 | alternativa |
| 31 | 1600x900 | 30 | referencia RX54: ~29.5 FPS com SPS 1600x738 |
| 33 | 1664x936 | 30 | experimental |
| 34 | 1728x972 | 30 | experimental |
| 35 | 1792x1008 | 30 | experimental |
| 20 | 1920x1080 | 20 | nitidez |
| 24 | 1920x1080 | 24 | experimental; emissor pode entregar ~20 FPS |

Remove caminho NV12/YUV420 (RX53), modos Full HD 15/18 da selecao e negociacao Full HD 30. Migra IDs antigos 15/18/21/30 para 20. Mantem limites de fallback do renderizador, protecao de memoria, PIN, audio, zoom, proporcao, recuperacao de atraso e fallback 480p apos sessao anormal. Perfil recomendado para selecao avancada nova: 1600/30. Selecionar terceiro perfil e ajustes avancados para percorrer perfis. O remetente escolhe SPS e FPS reais; diagnostico registra ambos. Nenhuma alteracao no swap, Android ou main. Sem prometer ganho de FPS para os novos perfis; testar com mesmo video, rede e audio. Nao remover glFinish nem protecoes de lifetime do buffer.
