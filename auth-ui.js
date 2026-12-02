(function(){
  const link=document.getElementById('accountNavLink');
  if(!link||!window.supabase||!window.TOCHKA_SUPABASE_URL||!window.TOCHKA_SUPABASE_ANON_KEY)return;
  const client=window.supabase.createClient(window.TOCHKA_SUPABASE_URL,window.TOCHKA_SUPABASE_ANON_KEY);
  client.auth.getSession().then(({data})=>{
    if(data.session){link.textContent='♙ Мой аккаунт';link.href='dashboard.html';link.setAttribute('aria-label','Мой аккаунт');}
    else{link.textContent='♙ Войти';link.href='account.html';link.setAttribute('aria-label','Войти');}
  });
})();
