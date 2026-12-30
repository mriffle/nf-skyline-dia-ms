"""The reference digest of the digest test: written from the cleavage rules alone, independent of every program and of the
workflow's own table (modules/digestion.nf). Do not copy a rule from there: a mistake in it has to show."""

# after: cuts after these residues; before: cuts before these; not_before: but not when the next residue is one of these
RULES = {
    'trypsin':      dict(after='KR',   before='',  not_before='P'),
    'trypsin/p':    dict(after='KR',   before='',  not_before=''),
    'lys-c':        dict(after='K',    before='',  not_before='P'),
    'lys-c/p':      dict(after='K',    before='',  not_before=''),
    'arg-c':        dict(after='R',    before='',  not_before='P'),
    'lys-n':        dict(after='',     before='K', not_before=''),
    'asp-n':        dict(after='',     before='D', not_before=''),
    'glu-c':        dict(after='E',    before='',  not_before=''),
    'chymotrypsin': dict(after='FWYL', before='',  not_before='P'),
}
RESIDUES = 'ACDEFGHIKLMNPQRSTVWY'
# What an ambiguous letter can stand for. Carafe and Osprey read it as all of these, DIA-NN and Skyline as itself.
AMBIGUOUS = {'X': RESIDUES + 'UO', 'B': 'DN', 'Z': 'EQ', 'J': 'IL'}
# Monoisotopic; cysteine is carbamidomethylated in every program's run
MASS = dict(G=57.02146372, A=71.03711379, S=87.03202841, P=97.05276385, V=99.06841391, T=101.04767847,
            C=103.00918448 + 57.02146372, L=113.08406398, I=113.08406398, N=114.04292744, D=115.02694302,
            Q=128.05857751, K=128.09496302, E=129.04259309, M=131.04048461, H=137.05891186, F=147.06841391,
            R=156.10111103, Y=163.06332853, W=186.07931295)


def is_standard(peptide):
    return all(residue in RESIDUES for residue in peptide)


def mz(peptide, charge):
    return (sum(MASS[residue] for residue in peptide) + 18.0105647) / charge + 1.00727647


def cuts(left, right, rule, ambiguous):
    """Whether the enzyme cuts between two residues."""
    lefts = AMBIGUOUS.get(left, left) if ambiguous else left
    rights = AMBIGUOUS.get(right, right) if ambiguous else right
    if any(x in rule['after'] for x in lefts) and not any(x in rule['not_before'] for x in rights):
        return True
    return any(x in rule['before'] for x in rights)


def digest(sequence, enzyme, missed, shortest, longest, ambiguous):
    """The peptides of one protein."""
    rule = RULES[enzyme]
    ends = [0] + [i + 1 for i in range(len(sequence) - 1) if cuts(sequence[i], sequence[i + 1], rule, ambiguous)] + [len(sequence)]
    found = set()
    for first in range(len(ends) - 1):
        for last in range(first + 1, min(first + missed + 1, len(ends) - 1) + 1):
            if shortest <= ends[last] - ends[first] <= longest:
                found.add(sequence[ends[first]:ends[last]])
    return found


def read_fasta(path):
    proteins, name = {}, None
    with open(path) as handle:
        for line in handle:
            if line.startswith('>'):
                name = line[1:].split()[0]
                proteins[name] = ''
            else:
                proteins[name] += line.strip()
    return proteins
