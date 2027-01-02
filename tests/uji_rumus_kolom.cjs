// Uji pembangun rumus kolom READONLY. Jalankan di folder tests: npm install hyperformula@3.4.0 --no-save && node uji_rumus_kolom.cjs
const { HyperFormula } = require('hyperformula');
const R = require('../rumus_kolom_builder.js');
const kolom = [['Tgl Masuk','calendar'],['Jam Masuk','time'],['Tgl Keluar','calendar'],['Jam Keluar','time'],['A','number'],['B','number'],['C','number'],['Cek1','checkbox'],['Cek2','checkbox'],['Cek3','checkbox'],['Jawab','dropdown'],['Ket','text'],['Datang','text'],['Layani','text'],['Hasil','readonly']].map(([judul,tipe])=>({judul,tipe,opsi:'Ya,Tidak,N/A'}));
let gagal=0; const cek=(n,a,b)=>{ if(JSON.stringify(a)!==JSON.stringify(b)){gagal++;console.log('GAGAL',n,'\n  dapat',JSON.stringify(a),'\n  harap',JSON.stringify(b));} };
const lama = {
 '[4]+[5]':'hitung','([4]+[5])/[6]*100':'persen','[4]/[5]*100':'persen','[4]*100/[5]':'persen','ROUND([4]/[5]*100,2)':'persen','ROUND(([4]+[5])/2,1)':'hitung','[4]+[5]*[6]':'hitung','[4]-([5]-[6])':'hitung',
 'IF(OR([12]="", [13]=""), 0, ([13]-[12])*1440)':'waktu','([13]-[12])*24*60':'waktu','([2]+[3]-[0]-[1])*1440':'waktu','(([2]+[3])-([0]+[1]))*24':'waktu','[2]-[0]':'waktu','MOD([3]-[1]+1,1)*1440':'waktu',
 'IF([7]="Ya", 1, 0)':'jika','IF(AND([7]="Ya", [8]="Ya", [9]="Ya"), 1, 0)':'centang','COUNTIF([7]:[9],"Ya")':'centang','COUNTIF([7]:[9],"Ya")/3*100':'centang','COUNTIF([7]:[9],"Ya")/(COUNTIF([7]:[9],"Ya")+COUNTIF([7]:[9],"Tidak"))*100':'centang',
 'SUM([4]:[6])':'ringkas','AVERAGE([4],[6])':'ringkas','[12]':'ambil',
 'IF(([13]-[12])*1440<=60,"Ya","Tidak")':'jika','IF([4]>=90,"Baik",IF([4]>=70,"Cukup","Kurang"))':'jika','IF(OR(AND([7]="Ya",[4]>5),[10]="N/A"),"x","")':'jika','IF(COUNTIF([7]:[9],"Ya")=3,"Patuh","Tidak Patuh")':'jika','IF([4]="","",IF([4]<=60,"Ya","Tidak"))':'jika','IF([0]>DATE(2026,1,5),1,0)':'jika','IF(ISNUMBER(SEARCH("icu",[11])),1,0)':'jika','IF([5]=0,0,[4]/[5]*100)':'jika',
 'RIGHT([11],5)':null,'TEXT([12],"hh:mm")':null,'COUNTA([4]:[6])':null,'IF([4]>1,1)':null,'[4]^2':null,'[4]+':null,'IF(AND(OR([4]=1,[5]=1),[6]=1),1,0)':null,'IF(OR([12]="",[4]=""),0,([13]-[12])*1440)':'jika'
};
const acak=(t)=>{const r=Math.random;const p=x=>String(x).padStart(2,'0');const j=()=>`${p(r()*24|0)}:${p(r()*60|0)}:00`;if(r()<.12)return null;
 return t==='calendar'?`${p(1+(r()*28|0))}/09/2026`:t==='time'?j():t==='number'?(r()*12|0):t==='checkbox'?(r()<.6?'Ya':'Tidak'):t==='dropdown'?['Ya','Tidak','N/A'][r()*3|0]:`${p(1+(r()*5|0))}/09/2026 ${j()}`;};
let banding=0;
for(const [f,j] of Object.entries(lama)){
  const b=R.rkBuka(f,kolom); cek('kenali '+f,b.m?b.m.jenis:null,j);
  if(!b.m) { try{console.log('  lanjutan:',f,'=>',R.rkJelaskanTeks(f,kolom));}catch(e){console.log('  lanjutan:',f,'=>',e.message)} continue; }
  console.log(f,' => ',b.dasar,'\n     ',R.rkJelaskan(b.m,kolom));
  cek('buka lagi '+f,R.rkKenali(b.dasar,kolom),b.m);
  for(let n=0;n<60;n++){const isi=kolom.map(k=>acak(k.tipe));const h=x=>{const v=R.rkHitungContoh(kolom,14,x,isi,HyperFormula);return typeof v.nilai==='number'?{nilai:Math.round(v.nilai*1e6)/1e6}:v};cek('hitung '+f+JSON.stringify(isi),h(b.dasar),h(f));banding++;}
}
// model baru -> teks -> kenali -> model sama, hasil benar
const H=(m,isi)=>{const s=R.rkSusun(m,kolom);const t=R.rkCetak(s.ast);cek('bolak-balik '+t,R.rkNorm(R.rkSusun(R.rkKenali(t,kolom),kolom).ast),R.rkNorm(s.ast));const v=R.rkHitungContoh(kolom,14,t,isi,HyperFormula);return [t,v.galat||v.nilai];};
const B=(j,x)=>({...R.rkModelBaru(j),...x});
let r;
r=H(B('waktu',{mulai:{i:1,j:''},selesai:{i:3,j:''},malam:true}),{1:'23:50:00',3:'00:10:00'});cek('malam',r[1],20);console.log(r);
r=H(B('waktu',{mulai:{i:0,j:1},selesai:{i:2,j:3}}),{0:'28/09/2026',1:'23:50:00',2:'29/09/2026',3:'00:10:00'});cek('tgl+jam',r[1],20);console.log(r);
r=H(B('persen',{atas:[4],bawah:[5]}),{4:5,5:0});cek('bagi 0',r[1],'');console.log(r);
r=H(B('persen',{atas:[4],bawah:[5]}),{4:5});cek('belum lengkap',r[1],'');
r=H(B('centang',{kolom:[7,8,10],hasil:'persen',sebut:'terisi'}),{7:'Ya',8:'Tidak',10:'N/A'});cek('tanpa N/A',r[1],50);console.log(r);
r=H(B('centang',{kolom:[7,8],hasil:'semua',ya:'Patuh',tidak:'Tidak Patuh'}),{7:'Ya',8:'Ya'});cek('semua',r[1],'Patuh');
const jw={cabang:[{syarat:[{kiri:{k:'hitung',m:{...R.rkModelBaru('waktu'),kosong:'biarkan',mulai:{i:12,j:''},selesai:{i:13,j:''}}},op:'<=',nilai:'60',hubung:'dan'}],hasil:{k:'teks',v:'Ya'}}]};
let salahBaru=0,salahLama=0,n=0;const p=x=>String(x).padStart(2,'0');
for(let m=0;m<1380;m+=3){const isi={12:`28/09/2026 ${p(m/60|0)}:${p(m%60)}:00`,13:`28/09/2026 ${p((m+60)/60|0)}:${p(m%60)}:00`};n++;if(H(B('jika',jw),isi)[1]!=='Ya')salahBaru++;if(R.rkHitungContoh(kolom,14,'IF(([13]-[12])*1440<=60,"Ya","Tidak")',isi,HyperFormula).nilai!=='Ya')salahLama++;}
cek('tepat 60 menit',salahBaru,0);console.log(H(B('jika',jw),{})[0],'| tepat 60 menit: rumus lama salah',salahLama,'dari',n,', pembangun salah',salahBaru);
const jt=(i,op,nilai)=>B('jika',{cabang:[{syarat:[{kiri:{k:'kolom',i},op,nilai,hubung:'dan'}],hasil:{k:'angka',v:'1,5'}}],lain:{k:'kosong'}});
r=H(jt(1,'>=','14:00'),{1:'14:00:00'});cek('jam',r[1],1.5);console.log(r);r=H(jt(0,'<','2026-09-28'),{0:'27/09/2026'});cek('tgl',r[1],1.5);r=H(jt(11,'tidak_berisi','icu'),{11:'Ruang Mawar'});cek('kata',r[1],1.5);r=H(jt(10,'=','N/A'),{10:'N/A'});cek('dropdown',r[1],1.5);console.log(r);
r=H(jt(7,'=','Ya'),{});cek('centang belum disentuh',r[1],'');console.log(r);
cek('geser',R.rkGeserIndeks('[1]+[5]/[3]',3),'[1]+[4]/[3]');
cek('belum lengkap',R.rkSusun(R.rkModelBaru('jika'),kolom).ast,null);
console.log(gagal?gagal+' GAGAL':'SEMUA LULUS', banding,'perbandingan hitungan acak');
