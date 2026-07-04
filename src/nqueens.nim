## Fast N-Queens solver — pipes a CNF encoding to MiniSat.
##
## Two at-most-one encodings:
##   - pairwise: O(k^2) clauses per group, 0 aux vars, strongest propagation
##   - sinz:     O(k) clauses per group, k-1 aux vars (Sinz sequential / ladder)

import std/[osproc, streams, strutils, os, monotimes, times, parseopt, random]

type
  Encoding* = enum
    encAuto = "auto"            # hybrid for N<=150, hybridrev for N>150 (empirical)
    encPairwise = "pairwise"    # pairwise AMO everywhere
    encSinz = "sinz"            # Sinz sequential AMO everywhere
    encHybrid = "hybrid"        # Sinz on rows+cols, pairwise on diagonals
    encHybridRev = "hybridrev"  # pairwise on rows+cols, Sinz on diagonals

  SolveStats* = object
    n*: int
    enc*: Encoding
    nVars*: int
    nClauses*: int
    cnfBytes*: int
    genNs*: int64        # CNF construction in memory
    spawnNs*: int64      # spawn + write + wait + read
    parseNs*: int64      # parse + decode
    totalNs*: int64
    sat*: bool

const AutoFlipN = 150
proc resolveAuto(n: int, enc: Encoding): Encoding =
  if enc == encAuto:
    if n <= AutoFlipN: encHybrid else: encHybridRev
  else: enc

# ---------- fast itoa into a string buffer ----------

proc writeInt(buf: var string, x: int) {.inline.} =
  if x == 0:
    buf.add '0'
    return
  var v = x
  if v < 0:
    buf.add '-'
    v = -v
  var tmp {.noinit.}: array[20, char]
  var idx = 0
  while v > 0:
    tmp[idx] = char(ord('0') + (v mod 10))
    v = v div 10
    inc idx
  for i in countdown(idx - 1, 0):
    buf.add tmp[i]

template emitLit(buf: var string, lit: int) =
  buf.writeInt(lit)
  buf.add ' '

template endClause(buf: var string) =
  buf.add "0\n"

# ---------- at-most-one encoders ----------

proc emitALO(buf: var string, vars: openArray[int]) {.inline.} =
  ## at-least-one: (v1 v2 ... vk 0)
  for v in vars:
    buf.emitLit(v)
  buf.endClause()

proc emitAMO_pairwise(buf: var string, vars: openArray[int],
                      clauseCount: var int) {.inline.} =
  ## at-most-one, pairwise: for each i<j emit (-vi -vj 0)
  let k = vars.len
  for i in 0 ..< k - 1:
    let a = -vars[i]
    for j in i + 1 ..< k:
      buf.emitLit(a)
      buf.emitLit(-vars[j])
      buf.endClause()
      inc clauseCount

proc emitAMO_sinz(buf: var string, vars: openArray[int],
                  nextVar: var int, clauseCount: var int) {.inline.} =
  ## at-most-one, Sinz sequential (ladder):
  ## introduce aux s_1..s_{k-1}; total 3k-4 clauses (for k>=2)
  let k = vars.len
  if k < 2: return
  if k == 2:
    # degenerate: just (-v1 -v2 0)
    buf.emitLit(-vars[0]); buf.emitLit(-vars[1]); buf.endClause()
    inc clauseCount
    return
  let s0 = nextVar
  nextVar += k - 1
  template sVar(i: int): int = s0 + i   # s_1 = s0, s_2 = s0+1, ...
  # (-x_1 v s_1)
  buf.emitLit(-vars[0]); buf.emitLit(sVar(0)); buf.endClause()
  inc clauseCount
  # for 1 < i < k:  (-x_i v s_i), (-s_{i-1} v s_i), (-x_i v -s_{i-1})
  for i in 1 ..< k - 1:
    buf.emitLit(-vars[i]);  buf.emitLit(sVar(i));     buf.endClause()
    buf.emitLit(-sVar(i-1)); buf.emitLit(sVar(i));    buf.endClause()
    buf.emitLit(-vars[i]);   buf.emitLit(-sVar(i-1)); buf.endClause()
    inc clauseCount, 3
  # (-x_k v -s_{k-1})
  buf.emitLit(-vars[k-1]); buf.emitLit(-sVar(k-2)); buf.endClause()
  inc clauseCount

proc emitAMO(buf: var string, vars: openArray[int], useSinz: bool,
             nextVar: var int, clauseCount: var int) {.inline.} =
  if useSinz: emitAMO_sinz(buf, vars, nextVar, clauseCount)
  else:       emitAMO_pairwise(buf, vars, clauseCount)

# ---------- problem encoding ----------

proc buildCNF(n: int, enc: Encoding): tuple[buf: string, nVars: int, nClauses: int] =
  # var index: queen at (row i, col j) -> i*n + j + 1
  template qvar(i, j: int): int = i * n + j + 1

  let effEnc = resolveAuto(n, enc)
  # Which AMO scheme applies to each constraint type
  let rcSinz = (effEnc == encSinz or effEnc == encHybrid)
  let dgSinz = (effEnc == encSinz or effEnc == encHybridRev)

  # Rough buffer pre-size — avoids reallocs for large N
  let initCap =
    case effEnc
    of encPairwise:   max(1024, 24 * n * n * n)
    of encSinz:       max(1024, 32 * n * n)
    of encHybrid:     max(1024, 16 * n * n * n div 2)   # rows+cols cheap, diags dominate
    of encHybridRev:  max(1024, 24 * n * n * n)         # rows+cols dominate
    of encAuto:       max(1024, 24 * n * n * n)         # unreachable after resolveAuto
  var buf = newStringOfCap(initCap)
  var nextVar = n * n + 1
  var nClauses = 0

  # reusable scratch
  var vars = newSeq[int](n)

  # rows: exactly-one (ALO + AMO)
  for i in 0 ..< n:
    for j in 0 ..< n: vars[j] = qvar(i, j)
    emitALO(buf, vars); inc nClauses
    emitAMO(buf, vars, rcSinz, nextVar, nClauses)

  # columns: at-most-one (ALO follows by pigeonhole)
  for j in 0 ..< n:
    for i in 0 ..< n: vars[i] = qvar(i, j)
    emitAMO(buf, vars, rcSinz, nextVar, nClauses)

  # main diagonals (i - j = d), d in -(n-1) .. (n-1)
  var diag = newSeqOfCap[int](n)
  for d in -(n - 1) .. (n - 1):
    diag.setLen(0)
    let iStart = max(0, d)
    let iEnd   = min(n - 1, n - 1 + d)
    for i in iStart .. iEnd:
      diag.add qvar(i, i - d)
    if diag.len >= 2:
      emitAMO(buf, diag, dgSinz, nextVar, nClauses)

  # anti-diagonals (i + j = d), d in 0 .. 2(n-1)
  for d in 0 .. 2 * (n - 1):
    diag.setLen(0)
    let iStart = max(0, d - (n - 1))
    let iEnd   = min(n - 1, d)
    for i in iStart .. iEnd:
      diag.add qvar(i, d - i)
    if diag.len >= 2:
      emitAMO(buf, diag, dgSinz, nextVar, nClauses)

  result = (buf, nextVar - 1, nClauses)

# ---------- run minisat ----------

proc tmpResultPath(): string =
  # tmpfs (RAM) — equivalent to in-memory; unlinked immediately after read.
  "/dev/shm/nqueens_" & $getCurrentProcessId() & "_" &
    $rand(1_000_000_000) & ".out"

type SolveOutcome = enum soSat, soUnsat, soIndet

proc runMinisat(cnfBuf: string, nVars, nClauses: int,
                extraArgs: seq[string], model: var seq[bool]): SolveOutcome =
  let tmp = tmpResultPath()
  defer:
    try: removeFile(tmp) except OSError: discard

  var args = @["-verb=0"]
  args.add extraArgs
  args.add "/dev/stdin"
  args.add tmp

  let p = startProcess(
    command = "/usr/bin/minisat",
    args = args,
    options = {poStdErrToStdOut}
  )

  # Header + body
  let header = "p cnf " & $nVars & " " & $nClauses & "\n"
  let s = p.inputStream
  s.write(header)
  s.write(cnfBuf)
  s.flush()
  s.close()

  # Drain minisat's stdout (small with -verb=0) so it doesn't block on pipe.
  discard p.outputStream.readAll()
  let code = p.waitForExit()

  case code
  of 20: return soUnsat
  of 10: discard
  else: return soIndet   # cpu-lim hit or interrupted

  # Parse result file: "SAT\n<lit> <lit> ... 0\n"
  let txt = readFile(tmp)
  let nl = txt.find('\n')
  if nl < 0: raise newException(IOError, "malformed minisat result")
  model.setLen(nVars + 1)
  for i in 0 .. nVars: model[i] = false
  var i = nl + 1
  let L = txt.len
  while i < L:
    # skip whitespace
    while i < L and txt[i] in {' ', '\t', '\n', '\r'}: inc i
    if i >= L: break
    var sign = 1
    if txt[i] == '-':
      sign = -1
      inc i
    var v = 0
    while i < L and txt[i] in {'0'..'9'}:
      v = v * 10 + (ord(txt[i]) - ord('0'))
      inc i
    if v == 0: break       # terminator
    if v <= nVars:
      model[v] = sign > 0
  return soSat

# ---------- output ----------

proc verifyBoard(board: openArray[int]): bool =
  let n = board.len
  var cols = newSeq[bool](n)
  var diag1 = newSeq[bool](2 * n)        # i - j shifted
  var diag2 = newSeq[bool](2 * n)        # i + j
  for i in 0 ..< n:
    let j = board[i]
    if j < 0 or j >= n: return false
    if cols[j]: return false
    if diag1[i - j + n]: return false
    if diag2[i + j]: return false
    cols[j] = true
    diag1[i - j + n] = true
    diag2[i + j] = true
  true

proc printBoard(board: openArray[int]) =
  let n = board.len
  for i in 0 ..< n:
    var row = newStringOfCap(2 * n)
    for j in 0 ..< n:
      if board[i] == j: row.add 'Q' else: row.add '.'
      if j != n - 1: row.add ' '
    echo row

proc printCompact(board: openArray[int]) =
  # cols-per-row: "[3, 1, 6, 2, 5, 7, 4, 0]"
  var s = "["
  for i, j in board:
    if i > 0: s.add ", "
    s.add($j)
  s.add "]"
  echo s

# ---------- main ----------

type
  OutMode = enum omBoard, omCompact, omNone

proc usage() =
  echo """nqueens [N] [options]

  -n=N, --n=N             board size (default 8)
  -e=ENC, --enc=ENC       auto (default) | pairwise | sinz | hybrid | hybridrev
                            auto: hybrid for N<=150, hybridrev for N>150
                            hybrid:    Sinz rows+cols, pairwise diagonals
                            hybridrev: pairwise rows+cols, Sinz diagonals
  -p=MODE, --print=MODE   board (default) | compact | none
  -b, --bench             benchmark mode: print timings (implies --print=none)
  -r=N, --repeat=N        repeat N times (for benchmark stability)
  --cpu-lim=SEC           minisat CPU time limit (reports sat=indet on timeout)
  --msat=ARGS             minisat args, e.g. --msat="-var-decay=0.85"
  --cnf-out=FILE          dump CNF to FILE instead of solving
  -h, --help"""

proc main() =
  randomize()
  var n = 8
  var enc = encAuto
  var outMode = omBoard
  var bench = false
  var repeat = 1
  var cnfOut = ""
  var extraArgs: seq[string]

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdArgument:
      n = parseInt(p.key)
    of cmdShortOption, cmdLongOption:
      case p.key
      of "n":            n = parseInt(p.val)
      of "e", "enc":
        case p.val
        of "auto":      enc = encAuto
        of "pairwise":  enc = encPairwise
        of "sinz":      enc = encSinz
        of "hybrid":    enc = encHybrid
        of "hybridrev": enc = encHybridRev
        else: quit("unknown encoding: " & p.val, 2)
      of "p", "print":
        case p.val
        of "board":   outMode = omBoard
        of "compact": outMode = omCompact
        of "none":    outMode = omNone
        else: quit("unknown print mode: " & p.val, 2)
      of "b", "bench":
        bench = true
        outMode = omNone
      of "r", "repeat": repeat = parseInt(p.val)
      of "cpu-lim":     extraArgs.add("-cpu-lim=" & p.val)
      of "msat":
        for a in p.val.splitWhitespace(): extraArgs.add a
      of "cnf-out":     cnfOut = p.val
      of "h", "help":   usage(); return
      else: quit("unknown option: " & p.key, 2)

  if n < 1: quit("N must be >= 1", 2)
  if n == 2 or n == 3:
    if not bench:
      echo "no solution exists for N=", n
    quit(1)

  var totalGen, totalSpawn, totalParse, totalAll: int64 = 0
  var lastOutcome = soIndet
  var lastBoard: seq[int]

  for trial in 1 .. repeat:
    let tAll0 = getMonoTime()

    let tGen0 = getMonoTime()
    let (cnfBuf, nVars, nClauses) = buildCNF(n, enc)
    let tGen1 = getMonoTime()

    if cnfOut.len > 0:
      var f = open(cnfOut, fmWrite)
      f.write("p cnf " & $nVars & " " & $nClauses & "\n")
      f.write(cnfBuf)
      f.close()
      if not bench:
        echo "wrote ", cnfOut, "  vars=", nVars, "  clauses=", nClauses,
             "  bytes=", cnfBuf.len + ("p cnf " & $nVars & " " & $nClauses & "\n").len
      return

    let tSpawn0 = getMonoTime()
    var model: seq[bool]
    let outcome = runMinisat(cnfBuf, nVars, nClauses, extraArgs, model)
    let tSpawn1 = getMonoTime()

    var board: seq[int]
    let tParse0 = getMonoTime()
    if outcome == soSat:
      board = newSeq[int](n)
      for i in 0 ..< n: board[i] = -1
      for i in 0 ..< n:
        for j in 0 ..< n:
          if model[i * n + j + 1]:
            board[i] = j
            break
    let tParse1 = getMonoTime()
    let tAll1 = getMonoTime()

    lastOutcome = outcome
    lastBoard = board

    totalGen   += inNanoseconds(tGen1 - tGen0)
    totalSpawn += inNanoseconds(tSpawn1 - tSpawn0)
    totalParse += inNanoseconds(tParse1 - tParse0)
    totalAll   += inNanoseconds(tAll1 - tAll0)

  let denom = repeat.int64
  let genNs   = totalGen   div denom
  let spawnNs = totalSpawn div denom
  let parseNs = totalParse div denom
  let allNs   = totalAll   div denom

  if bench:
    # One-line, machine-parseable: TSV
    # n enc sat gen_ms spawn_ms parse_ms total_ms repeats
    proc ms(ns: int64): string = formatFloat(ns.float / 1e6, ffDecimal, 3)
    let satStr = case lastOutcome
      of soSat: "true"
      of soUnsat: "false"
      of soIndet: "indet"
    echo "n=", n,
         "\tenc=", enc,
         "\tsat=", satStr,
         "\tgen_ms=",   ms(genNs),
         "\tsolve_ms=", ms(spawnNs),
         "\tparse_ms=", ms(parseNs),
         "\ttotal_ms=", ms(allNs),
         "\trepeats=", repeat
    if lastOutcome == soIndet: quit(5)
    return

  case lastOutcome
  of soUnsat:
    echo "UNSAT for N=", n
    quit(1)
  of soIndet:
    echo "INDETERMINATE (cpu limit hit?)"
    quit(5)
  of soSat: discard

  if not verifyBoard(lastBoard):
    echo "ERROR: solution failed verification"
    quit(3)

  case outMode
  of omBoard:   printBoard(lastBoard)
  of omCompact: printCompact(lastBoard)
  of omNone:    discard

when isMainModule:
  main()
