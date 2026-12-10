-- Cupom fiscal (NFC-e) pela Focus NFe (2026-12-10).
--
-- Cria:
--   * kit.ncm: NCM do kit (8 dígitos), obrigatório para emitir o cupom;
--   * EmpresaFiscal: configuração da NFC-e por empresa (ambiente, CFOP, CSOSN
--     e os tokens da Focus). Os tokens são SÓ DE GRAVAÇÃO para o app: ninguém
--     lê pelo app; só a função nfce (chave de serviço) usa;
--   * NotaFiscal: cupons emitidos (gravados só pela função nfce).
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

/* 1. NCM no kit */

alter table kit add column if not exists ncm varchar(8) null;
comment on column kit.ncm is 'NCM do kit (8 dígitos) para o cupom fiscal (NFC-e).';

/* 2. EmpresaFiscal */

create table if not exists empresafiscal
(
	empresaid bigint not null,
	ativo boolean not null default false,
	ambiente char(1) not null default 'H',
	cfop varchar(4) not null default '5102',
	csosn varchar(3) not null default '102',
	tokenhomologacao varchar(100) null,
	tokenproducao varchar(100) null,
	constraint pk_empresafiscal primary key (empresaid),
	constraint fk_empresafiscal_empresa foreign key (empresaid) references empresa (empresaid) on delete cascade,
	constraint ck_empresafiscal_ambiente check (ambiente in ('H','P'))
);

comment on table empresafiscal is 'Configuração do cupom fiscal (NFC-e) da empresa, emitido pela Focus NFe.';
comment on column empresafiscal.ativo is 'Emissão de cupom fiscal ligada para a empresa.';
comment on column empresafiscal.ambiente is 'H - Homologação (testes, sem valor fiscal) P - Produção';
comment on column empresafiscal.cfop is 'CFOP dos itens (padrão 5102 - venda de mercadoria adquirida/produzida... conferir com o contador).';
comment on column empresafiscal.csosn is 'CSOSN do Simples Nacional (padrão 102 - tributada sem permissão de crédito).';
comment on column empresafiscal.tokenhomologacao is 'Token da empresa na Focus NFe (homologação). Só a função nfce lê.';
comment on column empresafiscal.tokenproducao is 'Token da empresa na Focus NFe (produção). Só a função nfce lê.';

alter table public.empresafiscal enable row level security;
drop policy if exists empresafiscal_ler on public.empresafiscal;
drop policy if exists empresafiscal_gravar on public.empresafiscal;
-- Leitura (sem os tokens): qualquer usuário da empresa (o pedido precisa saber se está ligado).
create policy empresafiscal_ler on public.empresafiscal for select to authenticated
	using (public.app_pode_empresa(empresaid));
-- Gravação: só administradores da empresa (A ou E).
create policy empresafiscal_gravar on public.empresafiscal for all to authenticated
	using (public.app_is_admin() and public.app_pode_empresa(empresaid))
	with check (public.app_is_admin() and public.app_pode_empresa(empresaid));

-- Tokens: o app grava, mas não lê.
revoke all on public.empresafiscal from anon, authenticated;
grant select (empresaid, ativo, ambiente, cfop, csosn) on public.empresafiscal to authenticated;
grant insert, update on public.empresafiscal to authenticated;
grant delete on public.empresafiscal to authenticated;

-- Quais tokens já estão cadastrados (sem revelar o valor).
create or replace function public.app_empresafiscal_tokens(p_empresaid bigint)
returns table (temhomologacao boolean, temproducao boolean)
language sql stable security definer set search_path = public
as $$
	select coalesce(trim(f.tokenhomologacao), '') <> '', coalesce(trim(f.tokenproducao), '') <> ''
	from empresafiscal f
	where f.empresaid = p_empresaid and public.app_pode_empresa(p_empresaid)
$$;
revoke all on function public.app_empresafiscal_tokens(bigint) from public, anon;
grant execute on function public.app_empresafiscal_tokens(bigint) to authenticated;

/* 3. NotaFiscal */

create sequence if not exists notafiscal_notafiscalid_seq increment 1 start 1;

create table if not exists notafiscal
(
	notafiscalid bigint not null default nextval('notafiscal_notafiscalid_seq'),
	empresaid bigint not null,
	pedidoid bigint not null,
	referencia varchar(50) not null,
	ambiente char(1) not null,
	status varchar(30) not null,
	numero varchar(15) null,
	serie varchar(5) null,
	chave varchar(44) null,
	mensagem varchar(1000) null,
	caminhodanfe varchar(500) null,
	caminhoxml varchar(500) null,
	qrcodeurl varchar(1000) null,
	valortotal decimal(12,2) not null,
	cpfdestinatario varchar(14) null,
	dataemissao timestamp not null default now(),
	usuarioid bigint null,
	datacancelamento timestamp null,
	justificativacancelamento varchar(255) null,
	constraint pk_notafiscal primary key (notafiscalid),
	constraint uk_notafiscal_referencia unique (referencia),
	constraint fk_notafiscal_empresa foreign key (empresaid) references empresa (empresaid),
	constraint fk_notafiscal_pedido foreign key (pedidoid) references pedido (pedidoid),
	constraint ck_notafiscal_ambiente check (ambiente in ('H','P'))
);
alter sequence notafiscal_notafiscalid_seq owned by notafiscal.notafiscalid;
create index if not exists ixfk_notafiscal_pedido on notafiscal (pedidoid asc);
create index if not exists ixfk_notafiscal_empresa on notafiscal (empresaid asc);

comment on table notafiscal is 'Cupons fiscais (NFC-e) emitidos pela Focus NFe, um por tentativa de emissão do pedido.';
comment on column notafiscal.referencia is 'Referência enviada à Focus NFe (única).';
comment on column notafiscal.status is 'Status da Focus: autorizado, erro_autorizacao, denegado, cancelado.';

alter table public.notafiscal enable row level security;
drop policy if exists empresa_ler on public.notafiscal;
-- Só leitura pelo app; quem grava é a função nfce (chave de serviço).
create policy empresa_ler on public.notafiscal for select to authenticated
	using (public.app_pode_empresa(empresaid));
revoke insert, update, delete on public.notafiscal from anon, authenticated;
