# Cisco device images

Downloaded from official Cisco product pages on 2026-09-17. Catalyst images represent product families, not exact port counts or PoE variants. The 3750G-16TD image is model-specific. Assets retain their source format.

- `WS-C3750G-16TD.webp`: https://www.cisco.com/c/dam/en/us/products/collateral/switches/catalyst-3750-series-switches/product_data_sheet0900aecd80371991.doc/_jcr_content/renditions/product_data_sheet0900aecd80371991_2.jpg
- `Catalyst 2960-S.webp`: https://www.cisco.com/c/dam/en/us/products/collateral/switches/catalyst-2960-series-switches/product_data_sheet0900aecd806b0bd8.doc/_jcr_content/renditions/product_data_sheet0900aecd806b0bd8_1.jpg
- `Catalyst 2960-L.png`: https://www.cisco.com/c/dam/assets/swa/img/product-comparison/cisco_catalyst_2960-l_series-600x400.png
- `Catalyst 2960-CX.png`: https://www.cisco.com/c/dam/assets/swa/img/product-comparison/cisco_catalyst_2960-cx_series-600x400.png
- `Catalyst 2960-X.png`: https://www.cisco.com/c/dam/assets/swa/img/product-comparison/cisco_catalyst_2960-x_series-600x400.png
- `Catalyst 3560-CX.png`: https://www.cisco.com/c/dam/assets/swa/img/product-comparison/cisco_catalyst_3560-cx_series-600x400.png
- `Catalyst 9200.png`: https://www.cisco.com/c/dam/assets/swa/img/product-comparison/cisco_catalyst_9200_series-600x400.png
- `Catalyst 9300.png`: https://www.cisco.com/c/dam/assets/swa/img/product-comparison/cisco_catalyst_9300_series-600x400.png
- `WS-C2960-24TC-L.jpg`: https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204606.eps/_jcr_content/renditions/204606.jpg (official front-panel illustration)
- `WS-C2960-24TT-L.jpg`: https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204607.eps/_jcr_content/renditions/204607.jpg (official front-panel illustration)
- `WS-C2960-48TC-L.webp`: https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204608.eps/_jcr_content/renditions/204608.jpg (official front-panel illustration)
- `WS-C2960-48TT-L.webp`: https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204609.eps/_jcr_content/renditions/204609.jpg (official front-panel illustration)
- `WS-C2960G-24TC-L.webp`: https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204610.eps/_jcr_content/renditions/204610.jpg (official front-panel illustration)
- `WS-C2960G-48TC-L.jpg`: https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204611.eps/_jcr_content/renditions/204611.jpg (official front-panel illustration)

## 2026-12-11 — models registered by agents that had no picture

Found by reading `admin_devices` (brand `cisco`, 91 devices): 8 models on 9 devices had no picture.
Every file comes from cisco.com itself and is tied to its model by an official caption or page title.
All were shrunk to 320 px wide (the app's rule since aa0010b5). The front-panel drawings were cut to the device body,
dropping the callout numbers, braces and the figure number.

| file | covers | source | link to the model |
|---|---|---|---|
| `WS-C2960-24TC-S.jpg` | WS-C2960-24TC-S, WS-C2960+24TC-S | https://www.cisco.com/c/dam/en/us/td/i/200001-300000/200001-210000/204001-205000/204631.eps/_jcr_content/renditions/204631.jpg | Catalyst 2960 hardware installation guide (`catalyst2960/hardware/installation/guide/2960_hg/higover.html`), Figure 1-2 «Catalyst 2960-Plus 24TC-S and 2960-24TC-S Switch Front Panel» |
| `WS-C2960-48TT-S.jpg` | WS-C2960-48TT-S | …/270001-280000/271001-272000/271431.eps/_jcr_content/renditions/271431.jpg | same guide, Figure 1-4 «Catalyst 2960-48TT-S Switch Front Panel» |
| `WS-C2960-24LT-L.jpg` | WS-C2960-24LT-L | …/200001-210000/204001-205000/204642.eps/_jcr_content/renditions/204642.jpg | same guide, Figure 1-10 «Catalyst 2960-24LT-L Switch Front Panel» |
| `WS-C3750G-48TS.webp` | WS-C3750G-48TS(-S/-E) | https://www.cisco.com/c/dam/en/us/support/docs/SWTG/ProductImages/switches-catalyst-3750g-48ts-switch.jpg | Cisco model page `support/switches/catalyst-3750g-48ts-switch/model.html` (retired; archive.org copy 2019-11-16): title and image alt «Cisco Catalyst 3750G-48TS Switch» |
| `WS-C3750E-24TD.webp` | WS-C3750E-24TD-S(-E) | https://www.cisco.com/c/dam/en/us/support/docs/SWTG/ProductImages/switches-catalyst-3750e-24td-s-switch.jpg | model page `catalyst-3750e-24td-s-switch/model.html` (retired; archive.org copy 2019-10-16): title and image alt «Cisco Catalyst 3750E-24TD-S Switch» |
| `WS-C3850-48T.webp` | WS-C3850-48T(-L/-S/-E) | https://www.cisco.com/c/dam/en/us/support/docs/SWTG/ProductImages/switches-catalyst-3850-48t-s-switch.jpg | model page `catalyst-3850-48t-s-switch/model.html` (retired; archive.org copy 2021-04-14): title «Cisco Catalyst 3850-48T-S Switch» |
| `WS-C2950T-24.webp` | WS-C2950T-24 | https://www.cisco.com/en/US/docs/switches/lan/catalyst2950/hardware/installation/legacy/hig2950_3.pdf (page 55) | Catalyst 2950 Desktop Switch Hardware Installation Guide 78-11157-05, Figure 2-12 «Catalyst 2950T-24 Switch» (figure 47337). Vector page rendered at 4×, then cut to the switch |

- The license suffix (-L LAN Base / -S IP Base / -E IP Services) does not change the 3750G, 3750-E or 3850 hardware, so those files are keyed without it.
  On the 2960 the -S and -L models have different front panels (separate figures in the guide), so they keep exact keys.
- `WS-C2960+24TC-L` already had a picture: the key drops «+», and Figure 1-8 of the same guide names both «2960-Plus 24TC-L and 2960-24TC-L».
- Rejected: the 2950T-24 model-page photo (`switches-catalyst-2950t-24-switch.jpg`) shows 24 ports without the two 10/100/1000 ports, so it is a different switch. The guide drawing shows them.
  The 3850 guide's only 48-port figure is the PoE «WS-C3850-48P-L», which is a different model.
- Left without a picture (no exact model in the record): `4960g`, `2960`, `2960G`, `2190`, and 22 records with no model.
