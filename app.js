const $=id=>document.getElementById(id);const camera=$("camera"),file=$("file"),portal=$("portal"),photo=$("photo"),empty=$("empty"),status=$("status"),throwBtn=$("throwBtn");let stream=null;
async function startCamera(){try{stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:"environment"},audio:false});camera.srcObject=stream;status.textContent="КАМЕРА ГОТОВА · ВЫБЕРИ ФОТО";}catch(e){status.textContent="КАМЕРА НЕДОСТУПНА · МОЖНО ВЫБРАТЬ ФОТО";}}
function choose(){file.click()}file.addEventListener("change",()=>{const f=file.files[0];if(!f)return;photo.src=URL.createObjectURL(f);portal.hidden=false;empty.hidden=true;throwBtn.disabled=false;status.textContent="ФОТО ГОТОВО · БРОСЬ В AR";});
function throwPhoto(){if(!photo.src)return;portal.classList.remove("thrown");void portal.offsetWidth;portal.classList.add("thrown");status.textContent="ОБЪЕКТ В ПРОСТРАНСТВЕ · ОБОЙДИ ЕГО";}
function reset(){portal.hidden=true;empty.hidden=false;throwBtn.disabled=true;status.textContent="КАМЕРА ГОТОВА · ВЫБЕРИ ФОТО";file.value="";}
$("cameraBtn").onclick=startCamera;$("photoBtn").onclick=choose;throwBtn.onclick=throwPhoto;$("resetBtn").onclick=reset;
