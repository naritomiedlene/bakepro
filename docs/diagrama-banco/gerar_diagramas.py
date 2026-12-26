"""Gera os diagramas do banco do BakePro (SVG por área + PDF com todas).

Uso (na raiz do projeto):
  python docs/diagrama-banco/gerar_diagramas.py                  usa estrutura.json
  python docs/diagrama-banco/gerar_diagramas.py "caminho.csv"    atualiza estrutura.json antes

O CSV vem de sql/diagrama_estrutura_banco.sql (SQL Editor do Supabase > Export
> Download CSV). Tabela nova: inclua em AREAS (e em GERAL); o script avisa quais
faltam. Só usa a biblioteca padrão; o PDF é impresso pelo Chrome ou Edge.
"""
import csv
import datetime
import heapq
import json
import pathlib
import re
import subprocess
import sys
import tempfile
from html import escape

PASTA = pathlib.Path(__file__).resolve().parent
ESTRUTURA = PASTA / 'estrutura.json'
G = 10  # passo da grade usada no traçado das linhas
LINHA = 14  # altura de uma linha de texto

# Cada área: colunas da esquerda para a direita, tabelas de cima para baixo.
# "@tabela" = caixa resumida de uma tabela detalhada em outra área.
AREAS = [
    ('1-cadastros', 'Cadastros, itens, receitas e produtos', [
        ['usuario', 'empresa', 'uf', 'configuracao'],
        ['@fornecedor', 'marca', 'categoria', 'produtoimagem'],
        ['tipoitem', 'item', 'produto'],
        ['unidade', 'ingrediente', 'material', 'produtoreceita'],
        ['itemimagem', 'receita'],
    ], ['configuracao', 'imagens', 'receita']),
    ('2-compras', 'Compras, embalagens e custo dos itens', [
        ['cartaopagamento', 'pagamentoparcelado', '@uf'],
        ['compra', 'fornecedor'],
        ['compraitem', 'embalagemdescricao', '@marca'],
        ['embalagemcompra', '@unidade'],
        ['itemcustohistorico', '@item', 'itemapelido'],
    ], []),
    ('3-kits', 'Kits, preços de venda e aplicativos de delivery', [
        ['classificacaokit', 'kitimagem'],
        ['kit'],
        ['kitproduto', 'kitembalagem', 'kitpreco'],
        ['@produto', '@item', 'delivery', 'empresadelivery'],
    ], ['imagens']),
    ('4-pedidos', 'Clientes, pedidos e entregas', [
        ['tipoendereco', 'clienteendereco', '@uf'],
        ['cliente', '@usuario', 'entregarapida', '@empresadelivery'],
        ['pedido'],
        ['pedidokit', 'pedidocomprovante', 'pedidofoto', '@notafiscal'],
        ['@kit'],
    ], ['comprovante']),
    ('5-fiscal', 'Cupom fiscal (NFC-e)', [
        ['empresafiscal'], ['@empresa'], ['notafiscal'], ['@pedido'],
    ], []),
    ('6-despesas', 'Despesas, impostos e taxas', [
        ['despesafixa', 'totaldespesas'],
        ['despesavariavel', 'empresasetup'],
        ['@item', 'parcela'],
        ['taxaadquirente'],
        ['adquirente'],
    ], []),
    ('7-estoque', 'Estoque, lotes e venda direta', [
        ['estoque', 'estoqueprod', 'vendadireta'],
        ['estoquelote', 'loteprod', 'vendadiretakit'],
        ['@item', '@compraitem', '@produto', '@kit', 'statusencomenda'],
    ], ['estoque']),
]
# Visão geral: mesmas áreas, só com os nomes das tabelas.
GERAL = [
    [('4-pedidos', ['tipoendereco', 'clienteendereco', 'cliente', 'entregarapida', 'pedido',
                    'pedidocomprovante', 'pedidofoto', 'pedidokit']),
     ('5-fiscal', ['notafiscal', 'empresafiscal'])],
    [('3-kits', ['empresadelivery', 'delivery', 'kitpreco', 'classificacaokit', 'kit', 'kitimagem',
                 'kitproduto', 'kitembalagem']),
     ('6-despesas', ['adquirente', 'taxaadquirente', 'parcela', 'despesafixa', 'totaldespesas',
                     'empresasetup', 'despesavariavel'])],
    [('1-cadastros', ['configuracao', 'empresa', 'usuario', 'uf', 'categoria', 'produto',
                      'produtoimagem', 'produtoreceita', 'receita', 'material', 'ingrediente',
                      'item', 'itemimagem', 'tipoitem', 'unidade', 'marca'])],
    [('7-estoque', ['vendadiretakit', 'vendadireta', 'statusencomenda', 'estoqueprod', 'loteprod',
                    'estoque', 'estoquelote']),
     ('2-compras', ['itemcustohistorico', 'itemapelido', 'compraitem', 'embalagemcompra',
                    'embalagemdescricao', 'compra', 'fornecedor', 'cartaopagamento',
                    'pagamentoparcelado'])],
]
NOTAS = {
    'configuracao': ('Tabela configuracao', [
        'Cada linha guarda uma opção de uma empresa (chave/valor).',
        'chave: nome fixo no código, no formato tela.opcao.',
        '  Ex.: fornecedor.cnpj_obrigatorio, pedido.frete_margem_pct',
        'valor: sempre texto (true/false, número ou lista).',
        'Linha ausente = vale o padrão definido no código.',
        'Opção nova não precisa de SQL.']),
    'imagens': ('Tabelas de imagem', [
        'A imagem fica no Supabase Storage; a linha só aponta para ela.',
        'Buckets: item-imagens, produto-imagens e kit-imagens.',
        'caminho: onde o arquivo está dentro do bucket.',
        'nomearquivo: nome original, usado no download.',
        'ordem: posição na galeria.']),
    'receita': ('Receita que vira item', [
        'item.receitaid liga o item à receita que o produz.',
        'Uma receita gera no máximo um item (uk_item_receitaid).']),
    'comprovante': ('Comprovantes e foto', [
        'pedidocomprovante: arquivo no bucket privado pedido-comprovantes.',
        'pedidofoto: custos, taxas e despesas congelados quando o',
        'pedido é pago; o lucro do pedido usa esses valores.']),
    'estoque': ('Situação', [
        'As tabelas já existem no banco, mas as telas de Estoque e',
        'Vendas ainda não foram implementadas no app.']),
}
CORES = {'normal': ('#d9ffd9', '#a4fba4'), 'geral': ('#ffb3ff', '#ff80ff'),
         'arquivo': ('#f2f4ff', '#d3d9fb'), 'ref': ('#f5f5f5', '#dedede')}
TIPOS = [('character varying', 'varchar'), ('timestamp without time zone', 'timestamp'),
         ('timestamp with time zone', 'timestamptz'), ('character(', 'char(')]


def carregar():
    if len(sys.argv) > 1:
        csv.field_size_limit(10**9)
        with open(sys.argv[1], encoding='utf-8-sig', newline='') as f:
            linhas = list(csv.reader(f))
        if linhas[0] != ['estrutura']:
            sys.exit('Este CSV não veio de sql/diagrama_estrutura_banco.sql.')
        dados = {'data': datetime.date.today().strftime('%d/%m/%Y'), 'tabelas': json.loads(linhas[1][0])}
        ESTRUTURA.write_text(json.dumps(dados, ensure_ascii=False, indent=1), encoding='utf-8')
    dados = json.loads(ESTRUTURA.read_text(encoding='utf-8'))
    return dados['data'], {t['tabela']: t for t in dados['tabelas']}


DATA, TAB = carregar()
AREA_DE = {t: (arq, tit) for arq, tit, cols, _ in AREAS for c in cols for t in c if t[0] != '@'}


def tipo(t):
    for a, b in TIPOS:
        t = t.replace(a, b)
    return t


def larg(s, tam=11.0, negrito=False):
    """Largura aproximada do texto em Arial."""
    n = 0
    for ch in s:
        n += 0.24 if ch in "iljI.,:;'|!" else 0.35 if ch in 'frt()[]-* ' else \
            0.88 if ch in 'mwMW«»@' else 0.7 if ch.isupper() else 0.57
    return n * tam * (1.08 if negrito else 1)


def restr(t, tp):
    return [k for k in TAB[t]['restricoes'] or [] if k['tipo'] == tp]


def eh_geral(t):
    """Sem empresaid e sem ligação (nem indireta) com uma empresa."""
    return all(c['nome'] != 'empresaid' for c in TAB[t]['colunas']) and \
        all(k['tabela_ref'] in TAB and eh_geral(k['tabela_ref']) for k in restr(t, 'f'))


def cols_indice(defin):
    corpo = re.search(r'USING \w+ \((.*)\)', defin.split(' WHERE ')[0]).group(1)
    corpo = re.sub(r'lower\(\((\w+)\)::text\)', r'lower(\1)', corpo)
    corpo = re.sub(r'COALESCE\((\w+),.*?\)::bigint\)', r'\1', corpo)
    if 'regexp_replace' in corpo:
        corpo = 'nome normalizado'
    return corpo


def unicos_exatos(t):
    """Conjuntos de colunas que não se repetem (define o 0..1 do lado da FK)."""
    r = [set(k['colunas']) for k in restr(t, 'p') + restr(t, 'u')]
    for i in TAB[t]['indices'] or []:
        if i['unico'] and ' WHERE ' not in i['definicao']:
            c = cols_indice(i['definicao'])
            if '(' not in c:
                r.append(set(c.split(', ')))
    return r


class Caixa:
    def __init__(self, nome, modo):
        self.nome, self.modo = nome, modo  # modo: completa | ref | nome
        t = TAB[nome]
        col_e = {c['nome'] for c in t['colunas']}
        self.cor = 'ref' if modo == 'ref' else 'arquivo' if 'caminho' in col_e else \
            'geral' if eh_geral(nome) else 'normal'
        self.linhas = []  # (tipo, marca, chave, texto, sublinhado)
        pk = [c for k in restr(nome, 'p') for c in k['colunas']]
        fk = {c for k in restr(nome, 'f') for c in k['colunas']}
        un = {c for k in restr(nome, 'u') for c in k['colunas']}
        if modo == 'ref':
            for c in t['colunas']:
                if c['nome'] in pk:
                    self.linhas.append(('col', '*', 'PK', f"{c['nome']}: {tipo(c['tipo'])}", False))
            self.linhas.append(('obs', '', '', f'ver {AREA_DE[nome][0]}', False))
        elif modo == 'completa':
            self.linhas.append(('sec', '', '', '«column»', False))
            for c in t['colunas']:
                chave = 'PF' if c['nome'] in pk and c['nome'] in fk else 'PK' if c['nome'] in pk \
                    else 'FK' if c['nome'] in fk else ''
                self.linhas.append(('col', '*' if c['obrigatoria'] else '', chave,
                                    f"{c['nome']}: {tipo(c['tipo'])}", c['nome'] in un))
            self.linhas.append(('sep', '', '', '', False))
            da_restr = {k['nome'] for k in t['restricoes'] or []}
            idx = [i for i in t['indices'] or [] if i['nome'] not in da_restr]

            def secao(tit, itens):
                if itens:
                    self.linhas.append(('sec', '', '', tit, False))
                    self.linhas.extend(('op', '+', '', x, False) for x in itens)
            nc = lambda k: f"{k['nome']}({', '.join(k['colunas'] or [])})"
            ix = lambda i: f"{i['nome']}({cols_indice(i['definicao'])})" + \
                (' [parcial]' if ' WHERE ' in i['definicao'] else '')
            secao('«FK»', [nc(k) for k in restr(nome, 'f')])
            secao('«index»', [ix(i) for i in idx if not i['unico']])
            secao('«PK»', [nc(k) for k in restr(nome, 'p')])
            secao('«unique»', [nc(k) for k in restr(nome, 'u')] + [ix(i) for i in idx if i['unico']])
            secao('«check»', [nc(k) for k in restr(nome, 'c')])
        # quebra as linhas compridas dos índices
        novas = []
        for l in self.linhas:
            if l[0] == 'op' and larg(l[3]) > 330 and ', ' in l[3]:
                p, linha = l[3].split(', '), ''
                pri = True
                for i, x in enumerate(p):
                    x += ', ' if i < len(p) - 1 else ''
                    if linha and larg(linha + x) > 330:
                        novas.append(('op', '+' if pri else '', '', linha if pri else '    ' + linha, False))
                        pri, linha = False, ''
                    linha += x
                novas.append(('op', '', '', '    ' + linha, False))
            else:
                novas.append(l)
        self.linhas = novas
        w = max([larg(nome, 12, True) + 30] + [larg(l[3]) + (46 if l[0] in ('col', 'op') else 24) for l in self.linhas])
        h = 26 + (sum(8 if l[0] == 'sep' else LINHA for l in self.linhas) + 10 if self.linhas else 0)
        self.w, self.h = teto(w), teto(h)
        self.x = self.y = 0

    def svg(self):
        x, y, w, h = self.x, self.y, self.w, self.h
        s = [f'<g><rect x="{x+3}" y="{y+3}" width="{w}" height="{h}" rx="3" fill="#0002"/>'
             f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="3" fill="url(#g-{self.cor})" stroke="#111"/>'
             f'<text x="{x+w/2}" y="{y+18}" text-anchor="middle" font-size="12" font-weight="bold">{self.nome}</text>']
        if self.linhas:
            s.append(f'<path d="M{x} {y+26}H{x+w}" stroke="#111"/>')
        cy = y + 28
        for tp, marca, chave, txt, sub in self.linhas:
            if tp == 'sep':
                s.append(f'<path d="M{x} {cy+5}H{x+w}" stroke="#111"/>')
                cy += 8
                continue
            cy += LINHA
            if tp in ('sec', 'obs'):
                est = ' font-style="italic" fill="#444"' if tp == 'obs' else ''
                s.append(f'<text x="{x+12}" y="{cy-2}"{est}>{escape(txt)}</text>')
                continue
            if marca:
                s.append(f'<text x="{x+6}" y="{cy-2}">{marca}</text>')
            if chave:
                s.append(f'<text x="{x+13}" y="{cy-2}">{chave}</text>')
            dec = ' text-decoration="underline"' if sub else ''
            s.append(f'<text x="{x+36}" y="{cy-2}" xml:space="preserve"{dec}>{escape(txt)}</text>')
        return ''.join(s) + '</g>'


def teto(v, m=2 * G):
    return int(-(-v // m) * m)


def rotear(caixas, ligacoes, W, H, espaco, proibidos=()):
    """Traça linhas ortogonais (A*) desviando das caixas. ligacoes: [(origem, destino)]."""
    nx, ny = W // G + 1, H // G + 1
    bloq = bytearray(nx * ny)
    for c in caixas.values():
        for gx in range(max(0, c.x // G - 1), min(nx, (c.x + c.w) // G + 2)):
            for gy in range(max(0, c.y // G - 1), min(ny, (c.y + c.h) // G + 2)):
                bloq[gy * nx + gx] = 1
    for x, y, w, h in proibidos:
        for gx in range(x // G, min(nx, (x + w) // G + 1)):
            for gy in range(y // G, (y + h) // G + 1):
                bloq[gy * nx + gx] = 1
    usoh, usov, portas = {}, {}, set()

    def saidas(c):
        """Pontos na borda: (célula da borda, célula livre vizinha, direção de saída)."""
        x0, x1, y0, y1 = c.x // G, (c.x + c.w) // G, c.y // G, (c.y + c.h) // G
        r = []
        for gx in range(x0 + 2, x1 - 1):
            r += [((gx, y0), (gx, y0 - 2), 3), ((gx, y1), (gx, y1 + 2), 1)]
        for gy in range(y0 + 1, y1):
            r += [((x0, gy), (x0 - 2, gy), 2), ((x1, gy), (x1 + 2, gy), 0)]
        return [p for p in r if 0 <= p[1][0] < nx and 0 <= p[1][1] < ny
                and not bloq[p[1][1] * nx + p[1][0]]
                and all((p[0][0] + (d if p[2] in (1, 3) else 0), p[0][1] + (d if p[2] in (0, 2) else 0), p[2]) not in portas
                        for d in range(1 - espaco, espaco))]

    D = [(1, 0), (0, 1), (-1, 0), (0, -1)]
    cam = {}
    centro = lambda c: (c.x + c.w / 2, c.y + c.h / 2)
    dist = lambda l: sum(abs(a - b) for a, b in zip(centro(caixas[l[0]]), centro(caixas[l[1]])))
    for n in sorted(range(len(ligacoes)), key=lambda n: dist(ligacoes[n])):
        a, b = caixas[ligacoes[n][0]], caixas[ligacoes[n][1]]
        fim = {}
        for borda, livre, d in saidas(b):
            fim[(livre[0], livre[1], (d + 2) % 4)] = borda
        fx0, fx1 = min(f[0] for f in fim), max(f[0] for f in fim)
        fy0, fy1 = min(f[1] for f in fim), max(f[1] for f in fim)
        h = lambda x, y: max(fx0 - x, 0, x - fx1) + max(fy0 - y, 0, y - fy1)
        custo, ant, fila = {}, {}, []
        for borda, livre, d in saidas(a):
            e = (livre[0], livre[1], d)
            custo[e] = 0
            ant[e] = borda
            heapq.heappush(fila, (h(*livre), 0, e))
        achou = None
        while fila:
            _, g, e = heapq.heappop(fila)
            if g > custo[e]:
                continue
            if e in fim:
                achou = e
                break
            x, y, d = e
            for nd in (d, (d + 1) % 4, (d + 3) % 4):
                X, Y = x + D[nd][0], y + D[nd][1]
                if not (0 < X < nx - 1 and 0 < Y < ny - 1) or bloq[Y * nx + X]:
                    continue
                mesmo, outro = (usoh, usov) if nd in (0, 2) else (usov, usoh)
                c = g + 1 + (12 if nd != d else 0)
                if (X, Y) in mesmo or (nd != d and ((x, y) in usoh or (x, y) in usov)):
                    c += 400
                elif (X, Y) in outro:
                    c += 10
                else:
                    lado = ((X, Y - 1), (X, Y + 1)) if nd in (0, 2) else ((X - 1, Y), (X + 1, Y))
                    c += 4 * sum(p in mesmo for p in lado)
                ne = (X, Y, nd)
                if c < custo.get(ne, 1e9):
                    custo[ne] = c
                    ant[ne] = e
                    heapq.heappush(fila, (c + h(X, Y), c, ne))
        if achou is None:
            sys.exit(f'Sem caminho para {ligacoes[n]}: aumente o espaço entre as caixas.')
        pts, e = [fim[achou]], achou
        portas.add((*fim[achou], (achou[2] + 2) % 4))
        while len(e) == 3:
            pts.append(e[:2])
            ult, e = e, ant[e]
        portas.add((*e, ult[2]))
        pts.append(e)
        pts.reverse()
        cheio = [pts[0]]
        for p in pts[1:]:
            while cheio[-1] != p:
                q = cheio[-1]
                cheio.append((q[0] + (p[0] > q[0]) - (p[0] < q[0]), q[1] + (p[1] > q[1]) - (p[1] < q[1])))
        for p, q in zip(cheio, cheio[1:]):
            u = usoh if p[1] == q[1] else usov
            u[p] = u[q] = n
        enxuto = [cheio[0]] + [q for p, q, r in zip(cheio, cheio[1:], cheio[2:])
                               if (q[0] - p[0], q[1] - p[1]) != (r[0] - q[0], r[1] - q[1])] + [cheio[-1]]
        cam[n] = [(x * G, y * G) for x, y in enxuto]
    return cam, set(usoh) & set(usov)


def caminho_svg(pts, vert_cruz, cor='#111'):
    """Linha com um pequeno arco nos trechos verticais que cruzam outra linha."""
    cantos = set(pts)
    s = f'M{pts[0][0]} {pts[0][1]}'
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        if x0 == x1:
            sg = 1 if y1 > y0 else -1
            for y in range(y0 + sg * G, y1, sg * G):
                if (x0 // G, y // G) in vert_cruz and (x0, y) not in cantos:
                    s += f'V{y - 4 * sg}A4 4 0 0 {1 if sg > 0 else 0} {x0} {y + 4 * sg}'
        s += f'L{x1} {y1}'
    return f'<path d="{s}" fill="none" stroke="{cor}" marker-end="url(#seta)"/>'


def rotulo(txt, x, y, anc='middle', fundo=True):
    w = larg(txt, 10) + 4
    x0 = x - w / 2 if anc == 'middle' else x - 2 if anc == 'start' else x - w + 2
    r = f'<rect x="{x0:.0f}" y="{y-9}" width="{w:.0f}" height="12" fill="#fff" fill-opacity=".9"/>' if fundo else ''
    return r + f'<text x="{x}" y="{y}" font-size="10" text-anchor="{anc}">{escape(txt)}</text>', (x0, y - 9, x0 + w, y + 3)


def bate(a, b):
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


def moldura(titulo, W, H, corpo):
    grads = ''.join(f'<linearGradient id="g-{k}"><stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/>'
                    '</linearGradient>' for k, (a, b) in CORES.items())
    aba = larg('erd ' + titulo, 12, True) + 24
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" '
            'font-family="Arial, Helvetica, sans-serif" font-size="11" fill="#111">'
            f'<title>{escape(titulo)}</title><defs>{grads}<marker id="seta" viewBox="0 0 12 12" refX="11" refY="6" '
            'markerWidth="12" markerHeight="12" orient="auto" markerUnits="userSpaceOnUse">'
            '<path d="M1 1L11 6L1 11" fill="none" stroke="#111"/></marker></defs>'
            f'<rect width="{W}" height="{H}" fill="#fff"/><rect x=".5" y=".5" width="{W-1}" height="{H-1}" fill="none" stroke="#111"/>'
            f'<path d="M0 22H{aba-10:.0f}L{aba:.0f} 12V0" fill="none" stroke="#111"/>'
            f'<text x="8" y="16" font-size="12" font-weight="bold">erd {escape(titulo)}</text>{corpo}</svg>')


def legenda(x, y, linhas_extra):
    s = [f'<g font-size="11"><text x="{x}" y="{y}" fill="#00a">BakePro · estrutura do banco em {DATA}</text>']
    for i, (k, t) in enumerate([('normal', 'dados da empresa'), ('geral', 'tabela geral (todas as empresas)'),
                                ('arquivo', 'aponta para arquivo no Storage'), ('ref', 'detalhada em outro diagrama')]):
        xx = x + 340 + i * 215
        s.append(f'<rect x="{xx}" y="{y-10}" width="14" height="12" fill="url(#g-{k})" stroke="#111"/><text x="{xx+20}" y="{y}">{t}</text>')
    s += [f'<text x="{x}" y="{y+17*(i+1)}" fill="#444">{escape(l)}</text>' for i, l in enumerate(linhas_extra)]
    return ''.join(s) + '</g>'


def ligacoes_de(nomes_origem, presentes):
    r = []
    for t in nomes_origem:
        for k in restr(t, 'f'):
            if k['schema_ref'] == 'public' and k['tabela_ref'] in presentes:
                r.append((t, k['tabela_ref'], k))
    return r


def diagrama(arq, titulo, colunas, notas):
    caixas, topo, vao_x, vao_y, margem = {}, 110, 240, 80, 80
    cols = [[Caixa(t.lstrip('@'), 'ref' if t[0] == '@' else 'completa') for t in c] for c in colunas]
    alt = [sum(c.h for c in col) + vao_y * (len(col) - 1) for col in cols]
    x = margem
    for col, a in zip(cols, alt):
        w = max(c.w for c in col)
        folga = teto((max(alt) - a) / (len(col) + 1)) if len(col) else 0
        y = topo + folga
        for c in col:
            c.x, c.y = x + teto((w - c.w) / 2 - 2 * G + 1), y
            y += c.h + vao_y + folga
            y = teto(y)
            caixas[c.nome] = c
        x += w + vao_x
    W, H = teto(max(x - vao_x + margem, 1300)), teto(max(c.y + c.h for c in caixas.values()) + 70)
    com_detalhe = [c.nome for c in caixas.values() if c.modo == 'completa']
    ligs = ligacoes_de(com_detalhe, caixas)
    soltas = [t for t in caixas if t not in com_detalhe and not any(t in l[:2] for l in ligs)]
    ligs += ligacoes_de(soltas, caixas)
    cam, cruz = rotear(caixas, [(a, b) for a, b, _ in ligs], W, H, 3)
    s = [caminho_svg(cam[n], cruz) for n in cam] + [c.svg() for c in caixas.values()]
    ocup = [(c.x, c.y, c.x + c.w, c.y + c.h) for c in caixas.values()]
    # cardinalidade nas pontas
    for n, (a, b, k) in enumerate(ligs):
        obrig = all(c['obrigatoria'] for c in TAB[a]['colunas'] if c['nome'] in k['colunas'])
        unico = any(u <= set(k['colunas']) for u in unicos_exatos(a))
        p = cam[n]
        for (x0, y0), (x1, y1), txt in ((p[0], p[1], '0..1' if unico else '0..*'),
                                        (p[-1], p[-2], '1' if obrig else '0..1')):
            seta = 9 if (x0, y0) == p[-1] else 0  # afasta o texto da ponta da seta
            if y0 == y1:
                r, bx = rotulo(txt, x0 + (5 + seta if x1 > x0 else -5 - seta), y0 + 12, 'start' if x1 > x0 else 'end', False)
            else:
                r, bx = rotulo(txt, x0 + 6, y0 + (15 + seta if y1 > y0 else -6 - seta), 'start', False)
            s.append(r)
            ocup.append(bx)
    # nome da coluna de ligação no trecho mais livre
    for n, (a, b, k) in enumerate(ligs):
        ref = re.search(r'REFERENCES [\w."]+\(([^)]*)\)', k['definicao']).group(1)
        txt = f"({', '.join(k['colunas'])} = {ref})"
        melhor = None
        for (x0, y0), (x1, y1) in zip(cam[n], cam[n][1:]):
            comp = abs(x1 - x0) + abs(y1 - y0)
            for f in (.5, .4, .6, .3, .7, .2, .8):
                mx, my = x0 + (x1 - x0) * f, y0 + (y1 - y0) * f
                r, bx = rotulo(txt, round(mx), round(my) + (-4 if y0 == y1 else 4))
                sai = bx[0] < 2 or bx[2] > W - 2
                nota = 1000 * sum(bate(bx, o) for o in ocup) + 5000 * sai + abs(f - .5) * 50 - min(comp, 400) / 10 \
                    + (0 if y0 == y1 else 15)
                nota += 60 * sum(1 for m in cam if m != n for (p, q) in zip(cam[m], cam[m][1:])
                                 if bate(bx, (min(p[0], q[0]) - 1, min(p[1], q[1]) - 1, max(p[0], q[0]) + 1, max(p[1], q[1]) + 1)))
                if melhor is None or nota < melhor[0]:
                    melhor = (nota, r, bx)
        s.append(melhor[1])
        ocup.append(melhor[2])
        if melhor[0] >= 900:
            print(f'  aviso: rótulo apertado em {arq}: {a} {txt}')
    extra = ['* obrigatório · PK chave primária · FK chave estrangeira · PF as duas · sublinhado = faz parte de um unique · '
             'a seta vai da FK para a tabela referenciada']
    if 'empresa' not in caixas:
        extra.append('As ligações de empresaid com a tabela empresa não são desenhadas aqui; aparecem na seção «FK» de cada caixa.')
    s.append(legenda(30, 48, extra))
    if notas:
        nx, maior = 40, 0
        for nt in notas:
            tit, ls = NOTAS[nt]
            w = max(larg(l) for l in ls) + 30
            h = 30 + LINHA * len(ls)
            s.append(f'<path d="M{nx} {H}h{w-14:.0f}l14 14v{h-14}h-{w:.0f}z" fill="#fff7d6" stroke="#111"/>'
                     f'<text x="{nx+10}" y="{H+18}" font-weight="bold">{tit}</text>'
                     + ''.join(f'<text x="{nx+10}" y="{H+34+LINHA*i}" xml:space="preserve">{escape(l)}</text>' for i, l in enumerate(ls)))
            nx += int(w) + 40
            maior = max(maior, h)
        H += maior + 40
        W = max(W, nx)
    return moldura(titulo, W, H, ''.join(s)), W, H


def geral():
    caixas, x, fundos = {}, 80, []
    grau = {t: 0 for t in TAB}  # caixa mais alta para quem tem mais ligações
    for a, b, _ in ligacoes_de(TAB, TAB):
        grau[a] += b != 'empresa'
        grau[b] += b != 'empresa'
    tit = {a: t for a, t, *_ in AREAS}
    fim = []
    for col in GERAL:
        y = 130
        cxs = {t: Caixa(t, 'nome') for _, ts in col for t in ts}
        w = max(c.w for c in cxs.values())
        for arq, ts in col:
            y0 = y
            y += 60
            for t in ts:
                c = cxs[t]
                c.x, c.w, c.h, c.y = x, w, max(40, teto(grau[t] * 8 + 20)), y
                caixas[t] = c
                y += c.h + 40
            fundos.append((x - 50, y0, w + 100, y - y0 - 10, f"{arq[0]}. {tit[arq].replace(' de venda e aplicativos de', ' e')}"))
            y += 40
        fim.append(y)
        x += w + 230
    W, H = teto(x - 230 + 80), teto(max(fim) + 20)
    ligs = [l for l in ligacoes_de(TAB, caixas) if l[1] != 'empresa']
    vistos, pares = set(), []
    for a, b, _ in ligs:
        if (a, b) not in vistos:
            vistos.add((a, b))
            pares.append((a, b))
    cam, cruz = rotear(caixas, pares, W, H, 1, [(a, b, c, 20) for a, b, c, _, _ in fundos])
    pal = ['#1f5fbf', '#b3261e', '#1b7f3b', '#8a4bbf', '#b26a00', '#00798c', '#555']
    s = [f'<rect x="{a}" y="{b}" width="{c}" height="{d}" rx="8" fill="#f7f7fb" stroke="#c8c8d8"/>'
         f'<text x="{a+10}" y="{b+20}" font-size="12" font-weight="bold" fill="#335">{escape(t)}</text>' for a, b, c, d, t in fundos]
    s += [caminho_svg(cam[n], cruz, pal[int(AREA_DE[pares[n][1]][0][0]) - 1]) for n in cam]
    for c in caixas.values():
        s.append(c.svg().replace(f'y="{c.y+18}"', f'y="{c.y+c.h/2+4}"', 1))
        if any(q['nome'] == 'empresaid' for q in TAB[c.nome]['colunas']) and c.nome != 'empresa':
            s.append(f'<text x="{c.x+c.w-12}" y="{c.y+13}" font-size="10" fill="#1f5fbf">E</text>')
    s.append(legenda(30, 48, [
        'E = a tabela tem empresaid (as ligações com empresa não são desenhadas) · a seta vai da FK para a tabela referenciada',
        'A cor da linha indica a área da tabela referenciada.']))
    return moldura('Visão geral', W, H, ''.join(s)), W, H


def pdf(paginas):
    nav = next((p for p in (r'C:\Program Files\Google\Chrome\Application\chrome.exe',
                            r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
                            r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe') if pathlib.Path(p).exists()), None)
    if not nav:
        return print('Chrome/Edge não encontrado: PDF não gerado.')
    css = ''.join(f'@page p{i}{{size:{w}px {h}px;margin:0}}.p{i}{{page:p{i}}}' for i, (_, w, h) in enumerate(paginas))
    # ids únicos por página para os degradês não se misturarem
    corpo = ''.join(f'<div class="p{i}">{re.sub(r"(id=.|url\(#)(g-|seta)", rf"\g<1>p{i}\2", s)}</div>' for i, (s, _, _) in enumerate(paginas))
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        html = pathlib.Path(tmp, 'd.html')
        html.write_text(f'<!doctype html><meta charset="utf-8"><title>Diagrama do banco BakePro</title><style>body{{margin:0}}svg{{display:block}}div{{break-after:page;overflow:hidden}}div:last-child{{break-after:auto}}{css}</style>{corpo}', encoding='utf-8')
        subprocess.run([nav, '--headless=new', '--disable-gpu', f'--user-data-dir={tmp}/perfil', '--no-pdf-header-footer',
                        f'--print-to-pdf={PASTA / "diagrama-banco.pdf"}', html.as_uri()], check=True, capture_output=True, timeout=180)


def leiame():
    s = ['# Diagrama do banco de dados', '',
         f'Estrutura do banco em {DATA}: {len(TAB)} tabelas. Arquivo gerado por `gerar_diagramas.py`; não edite à mão.', '',
         '- [diagrama-banco.pdf](diagrama-banco.pdf): todos os diagramas, um por página',
         '- [0-visao-geral.svg](0-visao-geral.svg): todas as tabelas, só com os nomes']
    s += [f'- [{a}.svg]({a}.svg): {t}' for a, t, *_ in AREAS]
    s += ['', '## Como atualizar', '',
          '1. Rode `sql/diagrama_estrutura_banco.sql` no SQL Editor do Supabase e use Export > Download CSV.',
          '2. Na raiz do projeto: `python docs/diagrama-banco/gerar_diagramas.py "caminho do CSV"`.',
          '3. Se houver tabela nova, o script avisa: inclua-a em `AREAS` e `GERAL`, no começo do script.', '',
          '## Tabelas', '', '| Tabela | Diagrama | Descrição (comentário no banco) |', '|---|---|---|']
    s += [f"| `{t}` | {AREA_DE[t][0]} | {(TAB[t]['descricao'] or '').replace(chr(10), ' ').replace('|', '/')} |" for t in sorted(TAB)]
    (PASTA / 'README.md').write_text('\n'.join(s) + '\n', encoding='utf-8')


def main():
    na_geral = {t for c in GERAL for _, ts in c for t in ts}
    for nome, conj in (('AREAS', set(AREA_DE)), ('GERAL', na_geral)):
        if conj != set(TAB):
            sys.exit(f'{nome}: faltam {sorted(set(TAB) - conj)}; não existem mais no banco {sorted(conj - set(TAB))}')
    paginas = []
    for nome, r in [('0-visao-geral', geral())] + [(a[0], diagrama(*a)) for a in AREAS]:
        (PASTA / f'{nome}.svg').write_text(r[0], encoding='utf-8')
        paginas.append(r)
        print(nome, f'{r[1]}x{r[2]}')
    pdf(paginas)
    leiame()


main()
