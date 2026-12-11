-- Receita que virou item: ligação item ↔ receita (2026-12-10).
--
-- Cria:
--   * item.receitaid: o item produzido aponta para a receita que o fabrica
--     (opcional; no máximo um item por receita);
--   * item ligado: custo, unidade e rendimento vêm SEMPRE da receita
--     (custo unitário = custo da receita ÷ rendimento), gravados pelo banco;
--   * receita: quando o custo, o rendimento ou a unidade mudam, o item ligado
--     é atualizado, e os gatilhos que já existem levam o novo custo para os
--     ingredientes/materiais das outras receitas;
--   * trava contra ciclos: uma receita não pode usar (direta ou
--     indiretamente) o item feito a partir dela mesma;
--   * receita.virouitem acompanha a ligação (ligar marca; desligar ou excluir
--     o item desmarca). Receitas marcadas sem item continuam marcadas.
--
-- Não precisa de política nova de RLS: é só uma coluna na tabela item.
-- Rode tudo de uma vez no SQL Editor do Supabase.

/* 1. Coluna e restrições */

alter table item add column if not exists receitaid bigint null;
comment on column item.receitaid is 'Receita que produz o item (receita que virou item). Custo, unidade e rendimento vêm da receita.';

do $$
begin
	if not exists (select 1 from pg_constraint where conname = 'fk_item_receita') then
		alter table item add constraint fk_item_receita foreign key (receitaid) references receita (receitaid) on delete restrict;
	end if;
	if not exists (select 1 from pg_constraint where conname = 'uk_item_receitaid') then
		alter table item add constraint uk_item_receitaid unique (receitaid);
	end if;
end $$;

/* 2. Receitas de que uma receita depende (ela mesma + as receitas dos itens
      ligados que ela usa, em qualquer nível). Usada na trava de ciclos. */

create or replace function public.app_receita_dependencias(p_receitaid bigint)
returns table (receitaid bigint)
language sql
stable
security definer
set search_path = public
as $$
	with recursive dep(rid) as (
		select p_receitaid
		union
		select i.receitaid::bigint
		from dep
		join (
			select g.receitaid, g.itemid from ingrediente g
			union all
			select m.receitaid, m.itemid from material m
		) u on u.receitaid = dep.rid
		join item i on i.itemid = u.itemid
		where i.receitaid is not null
	)
	select rid from dep;
$$;

/* 3. Ingrediente/Material: trava contra ciclos */

create or replace function public.app_trava_ciclo_receita_item()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
	v_origem bigint;
	v_nome text;
begin
	select i.receitaid into v_origem from item i where i.itemid = new.itemid;
	if v_origem is null then
		return new;
	end if;
	if exists (select 1 from public.app_receita_dependencias(v_origem) d where d.receitaid = new.receitaid) then
		select r.nome into v_nome from receita r where r.receitaid = v_origem;
		raise exception using
			errcode = 'BK001',
			message = format('Não é possível usar este item aqui: ele é feito pela receita "%s", que depende desta receita. Isso criaria um ciclo.', coalesce(v_nome, '?'));
	end if;
	return new;
end;
$$;

drop trigger if exists trg_ingrediente_trava_ciclo on ingrediente;
create trigger trg_ingrediente_trava_ciclo
	before insert or update of itemid, receitaid on ingrediente
	for each row execute function public.app_trava_ciclo_receita_item();

drop trigger if exists trg_material_trava_ciclo on material;
create trigger trg_material_trava_ciclo
	before insert or update of itemid, receitaid on material
	for each row execute function public.app_trava_ciclo_receita_item();

/* 4. Item ligado: valores vêm da receita (e trava de ciclo ao ligar) */

create or replace function public.app_item_da_receita()
returns trigger
language plpgsql
set search_path = public
as $$
declare
	r record;
begin
	if new.receitaid is null then
		return new;
	end if;

	select rc.receitaid, rc.empresaid, rc.nome, rc.custoreceita, rc.qtdreceita, rc.unidadeid
		into r
		from receita rc where rc.receitaid = new.receitaid;
	if not found then
		raise exception using errcode = 'BK001', message = 'Receita não encontrada para ligar ao item.';
	end if;
	if r.empresaid is distinct from new.empresaid then
		raise exception using errcode = 'BK001', message = 'O item e a receita precisam ser da mesma empresa.';
	end if;

	-- Ao ligar um item que já é usado em receitas: a receita de origem não pode
	-- depender de nenhuma receita que use este item.
	if tg_op = 'UPDATE' and new.receitaid is distinct from old.receitaid then
		if exists (
			select 1 from public.app_receita_dependencias(new.receitaid) d
			where exists (select 1 from ingrediente g where g.receitaid = d.receitaid and g.itemid = new.itemid)
			   or exists (select 1 from material m where m.receitaid = d.receitaid and m.itemid = new.itemid)
		) then
			raise exception using
				errcode = 'BK001',
				message = format('Não é possível ligar este item à receita "%s": ela (ou uma receita usada por ela) já usa este item. Isso criaria um ciclo.', r.nome);
		end if;
	end if;

	new.origem := 'P';
	new.unidadeid := r.unidadeid;
	new.compraunidadeid := r.unidadeid;
	new.conteudounidadeid := r.unidadeid;
	new.qtdembalagem := 1;
	new.qtditemporembalagem := 1;
	new.conteudoitem := coalesce(r.qtdreceita, 0);
	new.qtdecomprada := coalesce(r.qtdreceita, 0);
	new.fatorconversao := 1;
	new.valorcompra := coalesce(r.custoreceita, 0);
	new.custounitario := case when coalesce(r.qtdreceita, 0) > 0 then coalesce(r.custoreceita, 0) / r.qtdreceita else 0 end;
	return new;
end;
$$;

drop trigger if exists trg_item_da_receita on item;
create trigger trg_item_da_receita
	before insert or update on item
	for each row execute function public.app_item_da_receita();

/* 5. receita.virouitem acompanha a ligação */

create or replace function public.app_item_sync_virouitem()
returns trigger
language plpgsql
set search_path = public
as $$
begin
	if tg_op in ('UPDATE', 'DELETE') and old.receitaid is not null
	   and (tg_op = 'DELETE' or new.receitaid is distinct from old.receitaid) then
		update receita set virouitem = false where receitaid = old.receitaid and virouitem;
	end if;
	if tg_op in ('INSERT', 'UPDATE') and new.receitaid is not null
	   and (tg_op = 'INSERT' or new.receitaid is distinct from old.receitaid) then
		update receita set virouitem = true where receitaid = new.receitaid and not coalesce(virouitem, false);
	end if;
	return null;
end;
$$;

drop trigger if exists trg_item_sync_virouitem on item;
create trigger trg_item_sync_virouitem
	after insert or update of receitaid or delete on item
	for each row execute function public.app_item_sync_virouitem();

/* 6. Receita mudou custo/rendimento/unidade: atualiza o item ligado.
      As colunas vão no SET para disparar os gatilhos "update of custounitario"
      que levam o custo aos ingredientes/materiais das outras receitas. */

create or replace function public.app_receita_atualiza_item()
returns trigger
language plpgsql
set search_path = public
as $$
begin
	update item i set
		unidadeid = new.unidadeid,
		compraunidadeid = new.unidadeid,
		conteudounidadeid = new.unidadeid,
		conteudoitem = coalesce(new.qtdreceita, 0),
		qtdecomprada = coalesce(new.qtdreceita, 0),
		valorcompra = coalesce(new.custoreceita, 0),
		custounitario = case when coalesce(new.qtdreceita, 0) > 0 then coalesce(new.custoreceita, 0) / new.qtdreceita else 0 end,
		dataatualizacao = now()
	where i.receitaid = new.receitaid;
	return null;
end;
$$;

drop trigger if exists trg_receita_atualiza_item on receita;
create trigger trg_receita_atualiza_item
	after update of custoreceita, qtdreceita, unidadeid on receita
	for each row
	when (old.custoreceita is distinct from new.custoreceita
	   or old.qtdreceita is distinct from new.qtdreceita
	   or old.unidadeid is distinct from new.unidadeid)
	execute function public.app_receita_atualiza_item();

/* 7. Conferência (opcional): itens ligados e suas receitas */
-- select i.itemid, i.nome, r.nome as receita, i.custounitario, r.custoreceita, r.qtdreceita
--   from item i join receita r on r.receitaid = i.receitaid order by i.nome;
