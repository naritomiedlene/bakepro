import 'package:bakepro/ajuda/ajuda_tela.dart';

/// Ajuda das telas do menu Controle de Acesso.
const Map<String, AjudaTela> ajudaAcesso = {
  'usuario': AjudaTela(
    titulo: 'Usuário',
    resumo: 'Quem entra no BakePro. Cada pessoa tem o próprio email e senha, e o perfil de acesso define o que ela pode usar.',
    passos: [
      'Confira se o perfil de acesso da pessoa já existe em "Perfil de acesso".',
      'Clique em Novo e preencha nome, sobrenome e email.',
      'Defina uma senha inicial com pelo menos 8 caracteres e passe para a pessoa.',
      'Escolha o perfil de acesso e salve. No primeiro acesso, o sistema pede para ela trocar a senha.',
    ],
    campos: [
      AjudaTopico('Email', 'É o login. Não pode se repetir entre usuários.'),
      AjudaTopico('Senha', 'Ao editar um usuário, deixe em branco para manter a senha atual. Se preencher, a senha é trocada.'),
      AjudaTopico('Status', 'Inativo não consegue entrar no sistema.'),
    ],
    duvidas: [
      AjudaTopico('A pessoa saiu da empresa. O que faço?', 'Edite o usuário e mude o status para Inativo. Se excluir, a conta de acesso dela também é apagada.'),
      AjudaTopico('O usuário não vê uma tela', 'A tela precisa estar marcada em "Funções do perfil" para o perfil dele. Depois de mudar, ele deve recarregar a página ou entrar de novo.'),
    ],
  ),
  'perfil': AjudaTela(
    titulo: 'Perfil de acesso',
    resumo: 'Grupos de permissão, como Atendimento ou Produção. Você libera as telas uma vez no perfil e usa o mesmo perfil em vários usuários.',
    passos: [
      'Clique em Novo, dê um nome e escolha o tipo.',
      'Salve. Se você tiver acesso, a tela "Funções do perfil" abre em seguida para marcar o que ele pode usar.',
      'Escolha o perfil no cadastro de cada usuário.',
    ],
    campos: [
      AjudaTopico('Tipo de perfil', '"Usuário" é para o dia a dia. "Administrativo da empresa" também pode ter as telas de administração, como usuários, impostos e configurações.'),
      AjudaTopico('Perfil ativo', 'Com o perfil inativo, os usuários dele ficam sem nenhuma função.'),
    ],
    duvidas: [
      AjudaTopico('Não consigo excluir um perfil', 'Ele está em uso. Troque o perfil dos usuários antes de excluir.'),
      AjudaTopico('Não consigo mudar o tipo ou a situação', 'No seu próprio perfil esses campos ficam travados, para você não perder o acesso por engano.'),
    ],
  ),
  'perfilfuncao': AjudaTela(
    titulo: 'Funções do perfil',
    resumo: 'Define quais telas cada perfil de acesso pode usar.',
    passos: [
      'Escolha o perfil na lista.',
      'Marque as funções liberadas. A caixa ao lado do nome do menu marca ou desmarca todas as funções dele.',
      'Clique em Salvar.',
    ],
    duvidas: [
      AjudaTopico('Uma função não pode ser marcada', 'Ela é só para perfis administrativos ou da plataforma. O motivo aparece embaixo do nome.'),
      AjudaTopico('Marquei e o usuário ainda não vê', 'Ele precisa recarregar a página ou entrar de novo.'),
    ],
  ),
  'funcao': AjudaTela(
    titulo: 'Funcionalidades e menus',
    resumo: 'Organiza o menu do sistema: o nome, a ordem e o menu em que cada funcionalidade aparece. Vale para todas as empresas.',
    passos: [
      'Use as setas para mudar a ordem dentro do menu.',
      'Use o lápis para mudar o nome, o menu ou o grupo.',
    ],
    campos: [
      AjudaTopico('Grupo', 'Subtítulo que junta funcionalidades dentro do menu, como "Cadastros básicos". É opcional.'),
      AjudaTopico('Exibir no menu', 'Desligado, a funcionalidade some do menu, mas não é bloqueada. Para bloquear, desmarque em "Funções do perfil".'),
    ],
  ),
};
