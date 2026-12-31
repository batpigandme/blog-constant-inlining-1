/**
* repeat.mjs -- runs every benchmark in several separate processes.
*
*   node repeat-runs/repeat.mjs [processes] > repeat-runs/YYYY-MM-DD-HOST-repeat-runs.results.txt
*
* Each pass runs every engine and variant once, in a shuffled order, so a slow
* spell on the machine doesn't land on one engine. The shuffle is seeded, so the
* order is the same every time. The default is 5 passes.
*
* Engines are found where ../run.sh finds them: Node.js via fnm, nvm, or PATH;
* V8 and SpiderMonkey under jsvu; and Bun through `bun x`. Each one's version is
* checked first, and a missing or wrong version stops the run. So does a wrong checksum.
*/
import { spawnSync } from 'node:child_process';
import { accessSync, constants } from 'node:fs';
import { homedir, arch, cpus, platform, release } from 'node:os';
import { join } from 'node:path';

const ROOT = join( import.meta.dirname, '..' );
const NVM = join( process.env.NVM_DIR || join( homedir(), '.nvm' ), 'versions', 'node' );
const JSVU = join( homedir(), '.jsvu', 'bin' );
const CHECKSUM = 'f04cd0ad';
const PASSES = Number( process.argv[ 2 ] || 5 );
const VARIANTS = [ '0-hardcoded', '1-file-scoped', '2-imported-esm', '3-imported-cjs', '4-aliased-esm' ];

function isExecutable( path ) {
	try {
		accessSync( path, constants.X_OK );
		return true;
	} catch {
		return false;
	}
}

function resolveNode( v ) {
	const target = `v${v}`;
	const fnmList = spawnSync( 'fnm', [ 'list' ], { encoding: 'utf8' } );
	if ( !fnmList.error && fnmList.status === 0 ) {
		const hasVer = fnmList.stdout.split( /\r?\n/ ).some( ( line ) => line.trim().split( /\s+/ ).includes( target ) );
		if ( hasVer ) {
			return [ 'fnm', 'exec', `--using=${target}`, 'node' ];
		}
	}
	const nvmBin = join( NVM, target, 'bin', 'node' );
	if ( isExecutable( nvmBin ) ) {
		return [ nvmBin ];
	}
	const sys = spawnSync( 'node', [ '--version' ], { encoding: 'utf8' } );
	if ( !sys.error && sys.status === 0 && sys.stdout.trim() === target ) {
		return [ 'node' ];
	}
	return [ nvmBin ];
}

const ENGINES = [];
for ( const v of [ '18.20.8', '24.24.0', '26.15.1' ] ) {
	ENGINES.push( { name: `node-${v}`, version: v, cmd: resolveNode( v ), ask: [ '--version' ], cjs: true } );
}
for ( const v of [ '1.3.14', '1.4.5', '1.5.0' ] ) {
	ENGINES.push( { name: `bun-${v}`, version: v, cmd: [ 'bun', 'x', `bun@${v}` ], ask: [ '--version' ], cjs: true } );
}
const v8Bin = isExecutable( join( JSVU, 'v8-16.2.97' ) ) ? join( JSVU, 'v8-16.2.97' ) : join( JSVU, 'v8' );
for ( const flags of [ [], [ '--no-turbolev' ] ] ) {
	ENGINES.push( { name: [ 'v8-16.2.97', ...flags ].join( ' ' ), version: '16.2.97', cmd: [ v8Bin, ...flags, '--module' ], ask: [ '-e', 'print(version())' ] } );
}
for ( const v of [ '161.0.1', '162.0' ] ) {
	for ( const flags of [ [], [ '--small-function-length=300' ] ] ) {
		ENGINES.push( { name: [ `spidermonkey-${v}`, ...flags ].join( ' ' ), version: v, cmd: [ join( JSVU, `spidermonkey-${v}` ), ...flags, '--module' ], ask: [ '--version' ] } );
	}
}

function run( cmd, args ) {
	const r = spawnSync( cmd[ 0 ], [ ...cmd.slice( 1 ), ...args ], { cwd: ROOT, encoding: 'utf8' } );
	return ( r.error || r.status !== 0 ) ? '' : r.stdout;
}

function fail( msg ) {
	console.error( `!! ${msg}` );
	process.exit( 1 );
}

// Small seeded generator (mulberry32), so the order can be repeated:
function rng( seed ) {
	return () => {
		seed = ( seed + 0x6d2b79f5 ) | 0;
		let t = Math.imul( seed ^ ( seed >>> 15 ), 1 | seed );
		t = ( t + Math.imul( t ^ ( t >>> 7 ), 61 | t ) ) ^ t;
		return ( ( t ^ ( t >>> 14 ) ) >>> 0 ) / 4294967296;
	};
}

function shuffle( arr, rand ) {
	for ( let i = arr.length - 1; i > 0; i-- ) {
		const j = Math.floor( rand() * ( i + 1 ) );
		[ arr[ i ], arr[ j ] ] = [ arr[ j ], arr[ i ] ];
	}
}

console.log( `# repeat.mjs ${new Date().toISOString()}; ${platform()} ${release()} ${arch()}; ${cpus()[ 0 ].model}` );
console.log( `# ${PASSES} processes per cell, shuffled within each pass` );

const cells = [];
for ( const e of ENGINES ) {
	// Ask with the same command that gets timed, less its benchmark flags:
	const base = e.cmd.filter( ( x ) => !x.startsWith( '--' ) || x.startsWith( '--using=' ) );
	const words = run( base, e.ask ).trim().split( /\s+/ );
	const found = words[ words.length - 1 ].replace( /^(v|JavaScript-C)/, '' );
	if ( found !== e.version ) {
		fail( `${e.name}: expected ${e.version}, found ${found || 'nothing'}` );
	}
	for ( const v of VARIANTS ) {
		if ( e.cjs || v !== '3-imported-cjs' ) {
			cells.push( { engine: e, variant: v, best: [] } );
		}
	}
}
console.log( `# versions checked: ${ENGINES.length} of ${ENGINES.length}` );

for ( let p = 0; p < PASSES; p++ ) {
	const order = cells.slice();
	shuffle( order, rng( p ) );
	for ( let i = 0; i < order.length; i++ ) {
		const c = order[ i ];
		const file = join( c.variant, ( c.variant === '3-imported-cjs' ) ? 'benchmark.cjs' : 'benchmark.mjs' );
		const out = run( c.engine.cmd, [ file ] );
		if ( !out.includes( `Checksum: ${CHECKSUM}` ) ) {
			fail( `${c.engine.name} ${c.variant}: wrong or missing checksum` );
		}
		const best = Number( /Best:\s+([\d.]+)/.exec( out )[ 1 ] );
		c.best.push( best );
		console.error( `[pass ${p + 1}/${PASSES}] (${i + 1}/${order.length}) ${c.engine.name} ${c.variant}: ${best.toFixed( 2 )} ns` );
	}
}

for ( const e of ENGINES ) {
	console.log( `\n## ${e.name}` );
	for ( const c of cells.filter( ( x ) => x.engine === e ) ) {
		const s = c.best.slice().sort( ( a, b ) => a - b );
		const mid = s.length >> 1;
		const med = ( s.length % 2 ) ? s[ mid ] : ( s[ mid - 1 ] + s[ mid ] ) / 2;
		console.log( `${c.variant.padEnd( 15 )} median ${med.toFixed( 2 )}  min ${s[ 0 ].toFixed( 2 )}  max ${s[ s.length - 1 ].toFixed( 2 )}  | ${c.best.map( ( x ) => x.toFixed( 2 ) ).join( ' ' )}` );
	}
}
