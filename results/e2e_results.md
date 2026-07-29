# End-to-End Encoder Results

Configuration:
- Sequence Length: 16
- Simulator: Verilator 5.048
- Test: testing/e2e/test_encoder.py

Results:
- HALT reached successfully
- X1_out bit-exact against golden.npz
- X3_out bit-exact against golden.npz

Performance:
- Measured cycles: 1,463,261
- Predicted cycles: 1,847,040
- Ratio (measured / predicted): 0.79

Status:
- FULL BERT ENCODER END-TO-END: PASS