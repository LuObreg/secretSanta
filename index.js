// From Supabase > Project Settings > API Keys. The publishable key is meant to be public.
const SUPABASE_URL = 'https://oaydrwlgqukruszlizif.supabase.co';
const SUPABASE_KEY = 'sb_publishable_0GMZ6KtCGYce_ru8Pd99GQ_kNVayUQD';

const $ = (id) => document.getElementById(id);
const SIN_CONEXION = 'No se pudo conectar. Probá de nuevo en un rato.';
let tieneClave = {};
let sesion = JSON.parse(localStorage.getItem('sesion'));

async function api(funcion, datos = {}) {
    const response = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${funcion}`, {
        method: 'POST',
        headers: { apikey: SUPABASE_KEY, 'Content-Type': 'application/json' },
        body: JSON.stringify(datos),
    });
    if (!response.ok) {
        // P0001 marks the messages written in setup.sql, which are meant for people to read.
        const { code, message } = await response.json().catch(() => ({}));
        throw new Error(`${funcion}: ${response.status}`, { cause: code === 'P0001' ? message : undefined });
    }
    return response.json();
}

// Runs an action with its button disabled and shows any failure in the message of its section.
async function ejecutar(boton, accion) {
    const error = boton.closest('section, #login-form').querySelector('[role=alert]');
    boton.disabled = true;
    error.textContent = '';
    try {
        await accion();
    } catch (e) {
        console.error(e);
        error.textContent = typeof e.cause === 'string' ? e.cause : SIN_CONEXION;
    } finally {
        boton.disabled = false;
    }
}

function crear(tag, texto = '') {
    const elemento = document.createElement(tag);
    elemento.textContent = texto;
    return elemento;
}

function mostrarLista(ul, deseos, vacia, conBorrar = false) {
    ul.replaceChildren(...deseos.map((deseo) => {
        const li = crear('li');
        const texto = crear('div');
        texto.append(crear('b', deseo.titulo));
        if (deseo.descripcion) texto.append(crear('p', deseo.descripcion));
        if (deseo.link) {
            const a = crear('a', 'Ver link');
            a.href = deseo.link;
            a.target = '_blank';
            a.rel = 'noopener noreferrer';
            const p = crear('p');
            p.append(a);
            texto.append(p);
        }
        li.append(texto);
        if (conBorrar) {
            const boton = crear('button', 'Borrar');
            boton.type = 'button';
            boton.setAttribute('aria-label', `Borrar ${deseo.titulo}`);
            boton.onclick = () => ejecutar(boton, async () =>
                mostrarPanel(await api('borrar_deseo', { ...sesion, p_id: deseo.id })));
            li.append(boton);
        }
        return li;
    }));
    if (!deseos.length) ul.append(crear('li', vacia));
}

// What Santa is editing, unsaved: a list of names per household.
let hogares = [];
// Who gives to whom among the saved people.
let regalos = {};
let conClave = new Set();

function mostrarHogares() {
    $('hogares').replaceChildren(...hogares.map((nombres, i) => {
        const ul = crear('ul');
        ul.append(...nombres.map((nombre) => {
            const texto = crear('div');
            texto.append(crear('b', nombre), crear('p', regalos[nombre] ? `Le regala a ${regalos[nombre]}` : 'Falta sortear'));
            const sinClave = crear('p', 'Todavía no eligió contraseña');
            sinClave.className = 'sin-clave';
            if (!conClave.has(nombre)) {
                texto.append(sinClave);
            } else {
                const olvido = crear('button', 'Borrar contraseña');
                olvido.type = 'button';
                olvido.className = 'olvido';
                olvido.setAttribute('aria-label', `Borrar contraseña de ${nombre}`);
                olvido.onclick = () => {
                    if (!confirm(`¿Borrar la contraseña de ${nombre}? Va a elegir una nueva la próxima vez que entre. Su lista no cambia.`)) return;
                    ejecutar(olvido, async () => {
                        const datos = await api('borrar_clave', { ...sesion, p_persona: nombre });
                        if (!datos) return salir();
                        conClave.delete(nombre);
                        olvido.replaceWith(sinClave);
                    });
                };
                texto.append(olvido);
            }
            const quitar = crear('button', 'Quitar');
            quitar.type = 'button';
            quitar.setAttribute('aria-label', `Quitar a ${nombre}`);
            quitar.onclick = () => {
                hogares[i] = nombres.filter((n) => n !== nombre);
                hogaresCambiados();
                $('hogares').children[i].focus();
            };
            const li = crear('li');
            li.append(texto, quitar);
            return li;
        }));

        const input = crear('input');
        input.maxLength = 30;
        input.placeholder = 'Nombre';
        input.autocomplete = 'off';
        input.setAttribute('aria-label', `Agregar persona al hogar ${i + 1}`);
        const boton = crear('button', 'Agregar');
        boton.type = 'button';
        boton.onclick = () => {
            agregarPersona(i, input.value);
            $('hogares').children[i].querySelector('input').focus();
        };
        input.onkeydown = (evento) => {
            if (evento.key !== 'Enter') return;
            evento.preventDefault();
            boton.click();
        };
        const agregar = crear('div');
        agregar.className = 'agregar';
        agregar.append(input, boton);

        const fieldset = crear('fieldset');
        fieldset.tabIndex = -1;
        fieldset.append(crear('legend', `Hogar ${i + 1}`), ul, agregar);
        return fieldset;
    }));
}

function hogaresCambiados() {
    mostrarHogares();
    $('aviso').textContent = 'Hay cambios sin guardar.';
}

// Adding someone who is already in another household moves them.
function agregarPersona(i, texto) {
    const escrito = texto.trim();
    if (!escrito) return;
    const nombre = [...hogares.flat(), ...Object.keys(regalos)]
        .find((n) => n.toLowerCase() === escrito.toLowerCase()) ?? escrito;
    hogares = hogares.map((nombres) => nombres.filter((n) => n !== nombre));
    hogares[i].push(nombre);
    hogaresCambiados();
}

function mostrarSanta({ monto, personas, listas }) {
    $('nuevo-monto').value = monto;
    $('para').replaceChildren(new Option('Elegí una persona', ''), ...Object.keys(listas).map((nombre) => new Option(nombre)));

    regalos = Object.fromEntries(personas.map((p) => [p.nombre, p.regala_a]));
    conClave = new Set(personas.filter((p) => p.tiene_clave).map((p) => p.nombre));
    const porHogar = new Map();
    for (const { nombre, hogar } of personas) porHogar.set(hogar, [...(porHogar.get(hogar) ?? []), nombre]);
    hogares = [...porHogar.values()];
    mostrarHogares();

    const invalido = hogares.some((nombres) => nombres.some((n) => !regalos[n] || nombres.includes(regalos[n])));
    $('aviso').textContent = invalido ? 'Cambiaron las personas o los hogares: hay que volver a sortear.' : '';
}

// Santa has no match or wishlist: the wish form asks whose list it is for.
function prepararSanta(datos) {
    $('mision').hidden = $('mi-lista').hidden = true;
    $('santa').hidden = $('para-campo').hidden = false;
    $('mi-lista-titulo').textContent = 'Agregar un deseo';
    $('titulo-label').textContent = 'Regalo';
    $('otras-titulo').textContent = 'Todas las listas';
    $('para').required = true;
    mostrarSanta(datos);
}

function mostrarPanel(datos) {
    if (!datos) return salir();
    const yo = sesion.p_nombre;
    const { regala_a, monto, listas, personas } = datos;

    $('yo').textContent = yo;
    if (!personas) {
        $('falta-sorteo').hidden = Boolean(regala_a);
        $('te-toca').hidden = $('que-quiere').hidden = !regala_a;
        $('regala-a').textContent = regala_a;
        $('monto').textContent = `$${monto.toLocaleString('es-AR')}`;
        mostrarLista($('lista-regala-a'), listas[regala_a] ?? [], 'Todavía no agregó nada a su lista.');
        mostrarLista($('mi-lista'), listas[yo], 'Tu lista está vacía. ¡Dale una pista a tu Santa!', true);
    } else if ($('panel').hidden) {
        prepararSanta(datos);
    }

    const otros = Object.keys(listas).filter((nombre) => nombre !== yo && nombre !== regala_a);
    const abiertas = [...document.querySelectorAll('#otras-listas [open]')].map((d) => d.dataset.nombre);
    $('otras-listas').replaceChildren(...otros.map((nombre) => {
        const details = crear('details');
        details.dataset.nombre = nombre;
        details.open = abiertas.includes(nombre);
        const ul = crear('ul');
        mostrarLista(ul, listas[nombre], 'Todavía no agregó nada.', Boolean(personas));
        details.append(crear('summary', `${nombre} (${listas[nombre].length})`), ul);
        return details;
    }));

    $('login').hidden = true;
    $('panel').hidden = false;
}

function salir() {
    localStorage.removeItem('sesion');
    location.reload();
}

const errorLogin = document.querySelector('#login .error');

$('salir').onclick = salir;

// The first time, the same form is used to choose a password.
$('nombre').onchange = () => {
    const primeraVez = tieneClave[$('nombre').value] === false;
    $('clave-label').textContent = primeraVez ? 'Elegí tu contraseña' : 'Contraseña';
    $('clave-ayuda').hidden = !primeraVez;
    $('entrar').textContent = primeraVez ? 'Guardar y entrar' : 'Entrar';
};

$('login-form').onsubmit = (evento) => {
    evento.preventDefault();
    ejecutar(evento.submitter, async () => {
        const intento = { p_nombre: $('nombre').value, p_clave: $('clave').value.trim() };
        const primeraVez = tieneClave[intento.p_nombre] === false;
        if (primeraVez && intento.p_clave.length < 4) {
            errorLogin.textContent = 'La contraseña tiene que tener 4 letras o números como mínimo.';
            return;
        }
        const datos = await api(primeraVez ? 'crear_clave' : 'entrar', intento);
        if (!datos) {
            errorLogin.textContent = 'Contraseña incorrecta. ¿Te la olvidaste? Pedile a Santa que la borre y elegís una nueva. Después de 10 intentos hay que esperar 15 minutos.';
            // Santa may have just reset it.
            tieneClave = await api('nombres');
            $('nombre').onchange();
            return;
        }
        sesion = intento;
        localStorage.setItem('sesion', JSON.stringify(sesion));
        mostrarPanel(datos);
        scrollTo(0, 0);
    });
};

$('deseo-form').onsubmit = (evento) => {
    evento.preventDefault();
    ejecutar(evento.submitter, async () => {
        mostrarPanel(await api('agregar_deseo', {
            ...sesion,
            p_persona: $('para').value || sesion.p_nombre,
            p_titulo: $('titulo').value,
            p_descripcion: $('descripcion').value,
            p_link: $('link').value,
        }));
        evento.target.reset();
    });
};

$('agregar-hogar').onclick = () => {
    hogares.push([]);
    hogaresCambiados();
    $('hogares').lastElementChild.querySelector('input').focus();
};

$('ajustes-form').onsubmit = (evento) => {
    evento.preventDefault();
    const sortear = evento.submitter.id === 'sortear';
    // Includes names that were typed without pressing "Agregar".
    [...document.querySelectorAll('#hogares input')].forEach((input, i) => agregarPersona(i, input.value));
    const quitados = Object.keys(regalos).filter((nombre) => !hogares.flat().includes(nombre));
    if (quitados.length && !confirm(`¿Quitar a ${quitados.join(', ')}? También se borran su contraseña y su lista de deseos.`)) return;
    // A new draw uses the password typed here, not the saved one, so it cannot happen by accident.
    const clave = sortear
        ? prompt('¡Ojo! Sortear de nuevo cambia a quién le regala cada persona, aunque ya lo haya visto.\n\nPara confirmar, escribí la contraseña de Santa:')
        : sesion.p_clave;
    if (!clave) return;
    ejecutar(evento.submitter, async () => {
        const datos = await api('guardar_ajustes', {
            p_nombre: sesion.p_nombre,
            p_clave: clave,
            p_monto: Number($('nuevo-monto').value),
            p_hogares: Object.fromEntries(hogares.flatMap((nombres, i) => nombres.map((nombre) => [nombre, String(i + 1)]))),
            p_sortear: sortear,
        });
        if (!datos && sortear) {
            document.querySelector('#santa [role=alert]').textContent = 'Contraseña incorrecta: no se sorteó ni se guardó nada.';
            return;
        }
        mostrarPanel(datos);
        if (datos) mostrarSanta(datos);
    });
};

async function iniciar() {
    try {
        tieneClave = await api('nombres');
        $('nombre').append(...Object.keys(tieneClave).map((nombre) => {
            if (nombre !== 'Santa') return new Option(nombre);
            // Phones ignore option styles, so the emoji does the highlighting there.
            const opcion = new Option('🎅 SANTA 🎅', nombre);
            opcion.className = 'santa';
            return opcion;
        }));
        if (sesion) mostrarPanel(await api('entrar', sesion));
    } catch (e) {
        console.error(e);
        errorLogin.textContent = SIN_CONEXION;
    }
}

iniciar();
