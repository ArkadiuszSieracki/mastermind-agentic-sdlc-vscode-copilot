#!/usr/bin/env python
"""
Run Mastermind 2.0 Test Suite with Coverage and Optional RAG Ingest

Usage:
  python run_tests.py                    # Run all tests
  python run_tests.py -k sampling_error  # Run selective test
  python run_tests.py --coverage         # Run with coverage report
  python run_tests.py --html             # Generate HTML coverage report
  python run_tests.py --rag-ingest       # Run tests + ingest coverage into RAG
  python run_tests.py -v --coverage      # Verbose + coverage
"""

from __future__ import annotations

import argparse
import sys
import subprocess
from pathlib import Path


def run_tests(args: argparse.Namespace) -> int:
    """Execute pytest with optional coverage and RAG ingest."""
    
    cmd = [sys.executable, "-m", "pytest", "tests/test_harness.py"]
    
    # Add verbose flag
    if args.verbose:
        cmd.append("-v")
    
    # Add selective test filter (-k flag)
    if args.keyword:
        cmd.extend(["-k", args.keyword])
    
    # Add coverage instrumentation (use full module paths)
    if args.coverage or args.html or args.rag_ingest:
        cmd.extend([
            "--cov=mastermind_mcp.server",
            "--cov=mastermind_mcp.rag",
            "--cov=mastermind_mcp.behaviorist",
            "--cov-report=term-missing",
            "--cov-report=xml",
        ])
    
    # Add HTML report generation
    if args.html or args.rag_ingest:
        cmd.append("--cov-report=html")
    
    print(f"Running: {' '.join(cmd)}\n")
    result = subprocess.run(cmd)
    
    if result.returncode != 0:
        print("\n[FAIL] Tests failed")
        return 1
    
    print("\n[PASS] Tests passed")
    
    # Optional: Ingest coverage into RAG
    if args.rag_ingest:
        try:
            ingest_coverage_to_rag()
        except Exception as e:
            print(f"\n[WARN] RAG ingest failed (non-blocking): {e}")
            # Don't fail the whole run if RAG ingest fails
    
    # Optional: Print HTML report path
    if args.html:
        html_path = Path("htmlcov/index.html").absolute()
        print(f"\n[INFO] HTML coverage report: file://{html_path}")
    
    return 0


def ingest_coverage_to_rag() -> None:
    """Ingest coverage.xml into RAG for deterministic behavior recording."""
    from mastermind_mcp.rag import RAGProvider
    
    coverage_file = Path("coverage.xml")
    if not coverage_file.exists():
        print("[WARN] coverage.xml not found; skipping RAG ingest")
        return
    
    try:
        content = coverage_file.read_text(encoding="utf-8")
        rag = RAGProvider()
        
        # Ingest as both 'coverage' and 'logs' topics for traceability
        rag.ingest(
            topic="coverage",
            content=content,
            metadata={"type": "pytest_coverage_xml", "version": "1.0"}
        )
        rag.ingest(
            topic="logs",
            content=content,
            metadata={"type": "pytest_coverage_xml", "version": "1.0"}
        )
        
        print("[PASS] Coverage ingested to RAG (coverage, logs topics)")
    except Exception as e:
        raise RuntimeError(f"Failed to ingest coverage: {e}")


def main() -> int:
    """Parse arguments and run tests."""
    parser = argparse.ArgumentParser(
        description="Run Mastermind 2.0 test suite with optional coverage",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  python run_tests.py
  python run_tests.py -k sampling_error
  python run_tests.py --coverage
  python run_tests.py -v --coverage --html
  python run_tests.py --rag-ingest
        """,
    )
    
    parser.add_argument(
        "-k",
        "--keyword",
        type=str,
        help="Run selective tests matching keyword (e.g., 'sampling_error')",
    )
    parser.add_argument(
        "-v",
        "--verbose",
        action="store_true",
        help="Verbose test output",
    )
    parser.add_argument(
        "--coverage",
        action="store_true",
        help="Generate coverage report (terminal + XML)",
    )
    parser.add_argument(
        "--html",
        action="store_true",
        help="Generate HTML coverage report (implies --coverage)",
    )
    parser.add_argument(
        "--rag-ingest",
        action="store_true",
        help="Ingest coverage.xml into RAG after tests (implies --coverage)",
    )
    
    args = parser.parse_args()
    
    try:
        return run_tests(args)
    except KeyboardInterrupt:
        print("\n[WARN] Interrupted by user")
        return 130
    except Exception as e:
        print(f"\n[FAIL] Error: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
