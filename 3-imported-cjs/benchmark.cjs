'use strict';

const mulwide = require("./mulwide.cjs");

function runRound( round, iters, out ) {
	// Use large starting values to test worst-case inputs.
	// XOR with round so each round differs.
	let a = 0xffffffff ^ round;
	let b = 0xaaaaaaaa ^ round;

	let acc = 0;
	for ( let iter = 0; iter < iters; iter++ ) {
		mulwide( a, b, out );
		acc ^= out[ 0 ] ^ out[ 1 ]; // Consume the output so the engine cannot optimize away the mulwide call.
		a--;
		b--;
	}
	return acc;
}

function benchmark( rounds, iters ) {
	// Allocate once outside the loop to avoid GC overhead during timing.
	const out = new Uint32Array( 2 );
	const durations = new Float64Array( rounds );

	// Warm up the JIT compiler with short rounds before timing.
	for ( let r = 0; r < 300; r++ ) {
		runRound( r, 400, out );
	}

	let checksum = 0;
	for ( let r = 0; r < rounds; r++ ) {
		const start = performance.now();
		checksum ^= runRound( r, iters, out ); // Consume the return value so the engine cannot optimize away runRound.
		durations[ r ] = performance.now() - start;
	}

	durations.sort(); // Float64Array sorts numerically by default
	const best_ns = ( 1e6 * durations[ 0 ] ) / iters;
	const mid = Math.floor( rounds / 2 );
	let median_dur = durations[ mid ];
	if ( rounds % 2 === 0 ) {
		median_dur = ( durations[ mid - 1 ] + durations[ mid ] ) / 2;
	}
	const median_ns = ( 1e6 * median_dur ) / iters;

	checksum = checksum >>> 0; // Convert to an unsigned 32-bit integer for output.

	console.log( `Best:     ${best_ns.toFixed( 2 )} ns/iter (${( 1e3 / best_ns ).toFixed( 2 )} M iter/s)` );
	console.log( `Median:   ${median_ns.toFixed( 2 )} ns/iter (${( 1e3 / median_ns ).toFixed( 2 )} M iter/s)` );
	console.log( `Checksum: ${checksum.toString( 16 ).padStart( 8, '0' )}` );
}

console.log( '## Benchmarking mulwide (Imported constant, CJS)\n' );
benchmark( 200, 5e5 );
