// Fixture-only native server adapter; loaded by local dev server, never the product.
(()=>{
 const baseCreate=window.supabase.createClient;
 const fixtureQuery=new URLSearchParams(location.search);
 if(fixtureQuery.has("other-owner"))window.__textCatalogFixture.changeOwner();
 const promised=import('/__mock_native__/tests/native-multi-041-fixture.mjs').then(({createNativeMulti041Fixture})=>{
  const server=createNativeMulti041Fixture(window.__textCatalogFixture.catalog);
  if(fixtureQuery.has('cap-denied'))server.setEnabled(false);
  window.__nativeMultiFixture=server;return server;
 });
 window.supabase.createClient=(...args)=>{
  const client=baseCreate(...args),original=client.functions.invoke.bind(client.functions);
  client.functions.invoke=async(name,options)=>{
   if(typeof options?.body?.action==='string'&&options.body.action.startsWith('multi-')){
    const session=(await client.auth.getSession()).data.session;
    if(options.headers?.Authorization!=='Bearer '+session.access_token)return {error:{message:'fixture owner denied'}};
    const server=await promised;
    try{return {data:await server.post(options.body)};}catch(error){return {error:{message:error.message}};}
   }
   return original(name,options);
  };
  return client;
 };
})();
