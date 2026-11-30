const SB_URL = 'https://omzuwszwhxipayxlbgbu.supabase.co';
const SB_KEY = 'sb_publishable_OyDnvbD1qZoPr1CVNl6Oaw_ypFRdghO';
async function sbRequest(path, body, type='application/json') {
 const response = await fetch(SB_URL + path, {method:'POST',headers:{apikey:SB_KEY,'Content-Type':type,Prefer:'return=minimal'},body});
 if(!response.ok) throw new Error('Submission failed ('+response.status+').');
}
async function insertRow(table,row){await sbRequest('/rest/v1/'+table,JSON.stringify(row));}
function bindSubmission(form,status,submit){form.addEventListener('submit',async e=>{e.preventDefault();if(!form.reportValidity())return;const button=form.querySelector('button[type=submit]');if(button.disabled)return;button.disabled=true;status.textContent='Submitting…';try{await submit(new FormData(form));form.reset();status.textContent='Thank you. Your submission has been received.';}catch(err){status.textContent=err.message+' Please try again later.';}finally{button.disabled=false;}});}
