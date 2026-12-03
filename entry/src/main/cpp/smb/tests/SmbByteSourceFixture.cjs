'use strict';

const assert = require('node:assert/strict');
const { SmbByteSource, SmbErrorCode } = require('./dist/features/network/SmbByteSource');
const { ByteReadError, ByteReadFailure } = require('./dist/core/player/SeekableByteSource');
const flush = () => new Promise((resolve) => setImmediate(resolve));

function request() {
    let resolve;
    let reject;
    const result = new Promise((done, failed) => {
        resolve = done;
        reject = failed;
    });
    return {
        result, resolve, reject,
        canceled: false,
        cancel() { this.canceled = true; }
    };
}

async function main() {
    const opens = [];
    const reads = [];
    const calls = [];
    const file = {
        size: 4294967304,
        closed: 0,
        readAt(offset, length) {
            calls.push({ offset, length });
            const pending = request();
            reads.push(pending);
            return pending;
        },
        close() { ++this.closed; }
    };
    const transport = {
        openFile(connection, name) {
            assert.equal(connection.requireEncryption, true);
            assert.equal(name, 'folder/page.bin');
            const pending = request();
            opens.push(pending);
            return pending;
        }
    };
    const connection = {
        host: 'fixture.local', share: 'fixture', requireEncryption: true,
        user: 'fixture-user', domain: '', password: 'fake-fixture-password'
    };
    const prepare = (allowed) => SmbByteSource.prepare(
        transport, connection, 'folder/page.bin', 'application/octet-stream', allowed);
    const isFailure = (failure) => (error) => error instanceof ByteReadError && error.failure === failure;

    assert.throws(() => prepare(() => false), isFailure(ByteReadFailure.UNAVAILABLE));
    assert.equal(opens.length, 0);
    const abandoned = prepare(() => true);
    abandoned.cancel();
    assert.equal(opens[0].canceled, true);
    opens[0].resolve(file);
    await assert.rejects(abandoned.result, isFailure(ByteReadFailure.UNAVAILABLE));
    assert.equal(file.closed, 1);

    const ready = prepare(() => true);
    opens[1].resolve(file);
    const source = await ready.result;
    const left = source.open();
    const right = source.open();
    await assert.rejects(left.readAt(-1, 8).result, isFailure(ByteReadFailure.RANGE_UNSUPPORTED));
    assert.equal((await left.readAt(source.size, 32).result).byteLength, 0);

    const slow = left.readAt(4294967301, 16);
    const newer = right.readAt(7, 2);
    await flush();
    assert.deepEqual(calls, [{offset: 4294967301, length: 3}]);
    slow.cancel();
    await assert.rejects(slow.result, isFailure(ByteReadFailure.UNAVAILABLE));
    assert.equal(reads[0].canceled, true);
    reads[0].resolve(new ArrayBuffer(3));
    await flush();
    assert.deepEqual(calls[1], {offset: 7, length: 2});
    reads[1].resolve(Uint8Array.from([10]).buffer);
    assert.deepEqual([...new Uint8Array(await newer.result)], [10]);

    const gone = right.readAt(101, 6);
    await flush();
    reads[2].reject(Object.assign(new Error(), {code: SmbErrorCode.TIMEOUT}));
    await assert.rejects(gone.result, isFailure(ByteReadFailure.TIMEOUT));

    const closeRead = left.readAt(0, 1);
    await flush();
    source.close();
    source.close();
    assert.equal(file.closed, 2);
    assert.equal(source.isCurrent(), false);
    assert.equal(reads[3].canceled, true);
    reads[3].resolve(new ArrayBuffer(1));
    await assert.rejects(closeRead.result, isFailure(ByteReadFailure.UNAVAILABLE));
    assert.throws(() => source.open(), isFailure(ByteReadFailure.UNAVAILABLE));
    console.log('PASS: injected SMB fixture verified gating, 4 GiB offset, range clamping, short read, queue, cancel, close and timeout mapping.');
}

main().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});